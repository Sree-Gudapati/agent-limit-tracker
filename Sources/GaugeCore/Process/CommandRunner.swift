import Foundation

/// Abstraction over launching an external executable and collecting its output.
/// Exists so adapters (e.g. ones that shell out to `claude` or `agy`) can be tested
/// against a fake without spawning real processes.
public protocol CommandRunner: Sendable {
    /// Runs `executable` with `arguments`, waiting up to `timeout` for it to finish.
    ///
    /// - Returns: stdout, decoded as UTF-8.
    /// - Throws: `CommandError.launchFailed` if the process could not be started,
    ///   `CommandError.timedOut` if it did not exit within `timeout` (the process is killed),
    ///   `CommandError.nonZeroExit` if it exited with a non-zero status,
    ///   `CancellationError` if the calling task is cancelled.
    func run(executable: URL, arguments: [String], timeout: Duration) async throws -> String
}

/// Errors produced by `CommandRunner.run`.
public enum CommandError: Error, Equatable {
    case timedOut
    case nonZeroExit(code: Int32, stderr: String)
    case launchFailed(String)
}

/// `CommandRunner` backed by `Foundation.Process`.
///
/// Runs child processes in an isolated working directory so CLIs like `claude` and
/// `agy` do not inherit the GUI app's working directory and scan protected user
/// folders (Desktop, Documents, Downloads), which macOS TCC attributes to Gauge.
public struct ProcessRunner: CommandRunner {
    private let workingDirectory: URL

    public init(workingDirectory: URL = Self.defaultWorkingDirectory()) {
        self.workingDirectory = workingDirectory
    }

    public static func defaultWorkingDirectory() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("gauge-runner-cwd", isDirectory: true)
    }

    public func run(executable: URL, arguments: [String], timeout: Duration) async throws -> String {
        try await run(executable: executable, arguments: arguments, timeout: timeout, exchange: nil)
    }

    /// A short request for a line-oriented server that exits on stdin EOF.
    struct Exchange: Sendable {
        let request: String
        let isReply: @Sendable (Data) -> Bool
    }

    func run(executable: URL, arguments: [String], timeout: Duration, exchange: Exchange?) async throws -> String {
        try Task.checkCancellation()

        try? FileManager.default.createDirectory(at: workingDirectory, withIntermediateDirectories: true)

        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = workingDirectory
        let input = exchange.map { _ in Pipe() }
        if let input, let exchange {
            // Queue the small handshake before launch, while the read end is open.
            let bytes = Data(exchange.request.utf8)
            precondition(bytes.count <= PIPE_BUF)
            try input.fileHandleForWriting.write(contentsOf: bytes)
            process.standardInput = input
        }

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let pipeGroup = DispatchGroup()
        let stdoutBuffer = PipeBuffer(group: pipeGroup)
        let stderrBuffer = PipeBuffer(group: pipeGroup)

        let stdoutHandle = stdoutPipe.fileHandleForReading
        let stderrHandle = stderrPipe.fileHandleForReading

        let installHandler: @Sendable (FileHandle, PipeBuffer) -> Void = { handle, buffer in
            handle.readabilityHandler = { readableHandle in
                let chunk = readableHandle.availableData
                if chunk.isEmpty {
                    buffer.close(handle: readableHandle)
                } else {
                    buffer.append(chunk)
                    if let exchange, buffer === stdoutBuffer, chunk.contains(10),
                       buffer.takeData().split(separator: 10).contains(where: exchange.isReply) {
                        try? input?.fileHandleForWriting.close()
                    }
                }
            }
        }

        // Start draining both pipes before launching so a child that fills the 64KB pipe
        // buffer cannot deadlock while we wait for termination. Each handler tears itself
        // down on EOF and leaves `pipeGroup` exactly once.
        installHandler(stdoutHandle, stdoutBuffer)
        installHandler(stderrHandle, stderrBuffer)

        let coordinator = WaitCoordinator()
        process.terminationHandler = { finishedProcess in
            coordinator.complete(with: .exited(finishedProcess.terminationStatus))
        }

        let cancelPipes: @Sendable () -> Void = {
            stdoutBuffer.close(handle: stdoutHandle)
            stderrBuffer.close(handle: stderrHandle)
        }

        do {
            try process.run()
        } catch {
            process.terminationHandler = nil
            cancelPipes()
            throw CommandError.launchFailed(error.localizedDescription)
        }

        let outcome = await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<WaitOutcome, Never>) in
                if coordinator.setContinuation(continuation) {
                    let timeoutTask = Task {
                        try? await Task.sleep(for: timeout)
                        guard !Task.isCancelled else { return }
                        coordinator.complete(with: .timedOut) {
                            terminateAndKill(process)
                        }
                    }
                    coordinator.setTimeoutTask(timeoutTask)
                }
            }
        } onCancel: {
            coordinator.complete(with: .cancelled) {
                terminateAndKill(process)
            }
        }

        process.terminationHandler = nil

        switch outcome {
        case .timedOut:
            cancelPipes()
            throw CommandError.timedOut
        case .cancelled:
            cancelPipes()
            throw CancellationError()
        case .exited(let exitStatus):
            // Wait for both readability handlers to reach EOF before reading the buffers,
            // so no concurrent read or append can happen outside the handlers.
            await withTaskCancellationHandler {
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    pipeGroup.notify(queue: .global()) {
                        continuation.resume()
                    }
                }
            } onCancel: {
                cancelPipes()
            }
            try Task.checkCancellation()

            let stdoutData = stdoutBuffer.takeData()
            let stderrData = stderrBuffer.takeData()

            guard exitStatus == 0 else {
                let stderrString = String(decoding: stderrData, as: UTF8.self)
                throw CommandError.nonZeroExit(code: exitStatus, stderr: stderrString)
            }

            return String(decoding: stdoutData, as: UTF8.self)
        }
    }
}

private func terminateAndKill(_ process: Process) {
    if process.isRunning {
        process.terminate()
        let pid = process.processIdentifier
        if pid > 0 {
            kill(pid, SIGKILL)
        }
    }
}

private enum WaitOutcome: Sendable {
    case exited(Int32)
    case timedOut
    case cancelled
}

/// Coordinates the single-resume race among process termination, timeout, and caller
/// cancellation, ensuring the timeout sleep task is cancelled on early exit.
private final class WaitCoordinator: @unchecked Sendable {
    private let lock = NSLock()
    private var outcome: WaitOutcome?
    private var continuation: CheckedContinuation<WaitOutcome, Never>?
    private var timeoutTask: Task<Void, Never>?

    func setContinuation(_ continuation: CheckedContinuation<WaitOutcome, Never>) -> Bool {
        lock.lock()
        if let resolved = outcome {
            lock.unlock()
            continuation.resume(returning: resolved)
            return false
        }
        self.continuation = continuation
        lock.unlock()
        return true
    }

    func setTimeoutTask(_ task: Task<Void, Never>) {
        lock.lock()
        if outcome != nil {
            lock.unlock()
            task.cancel()
            return
        }
        timeoutTask = task
        lock.unlock()
    }

    func complete(with newOutcome: WaitOutcome, onWin: (() -> Void)? = nil) {
        lock.lock()
        guard outcome == nil else {
            lock.unlock()
            return
        }
        outcome = newOutcome
        let cont = continuation
        continuation = nil
        let taskToCancel = timeoutTask
        timeoutTask = nil
        lock.unlock()

        onWin?()
        taskToCancel?.cancel()
        cont?.resume(returning: newOutcome)
    }
}

/// Synchronizes chunks appended by a pipe's `readabilityHandler` and ensures the handler
/// is cleared and `group.leave()` is called exactly once at EOF or teardown.
private final class PipeBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    private var closed = false
    private let group: DispatchGroup

    init(group: DispatchGroup) {
        self.group = group
        group.enter()
    }

    func append(_ chunk: Data) {
        lock.lock()
        data.append(chunk)
        lock.unlock()
    }

    func close(handle: FileHandle) {
        handle.readabilityHandler = nil
        lock.lock()
        let shouldLeave = !closed
        closed = true
        lock.unlock()
        if shouldLeave {
            group.leave()
        }
    }

    func takeData() -> Data {
        lock.lock()
        defer { lock.unlock() }
        return data
    }
}
