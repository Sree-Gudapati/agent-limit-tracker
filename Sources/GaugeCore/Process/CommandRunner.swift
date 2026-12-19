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
    ///   `CommandError.nonZeroExit` if it exited with a non-zero status.
    func run(executable: URL, arguments: [String], timeout: Duration) async throws -> String
}

/// Errors produced by `CommandRunner.run`.
public enum CommandError: Error, Equatable {
    case timedOut
    case nonZeroExit(code: Int32, stderr: String)
    case launchFailed(String)
}

/// `CommandRunner` backed by `Foundation.Process`.
public struct ProcessRunner: CommandRunner {
    public init() {}

    public func run(executable: URL, arguments: [String], timeout: Duration) async throws -> String {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        // Collect each pipe's full output on its own background queue, started before the
        // process waits, so the child never blocks writing into a full 64KB pipe buffer while
        // we're blocked waiting on it (which would deadlock permanently).
        let stdoutBox = Mutex<Data>(Data())
        let stderrBox = Mutex<Data>(Data())

        stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if !chunk.isEmpty {
                stdoutBox.withLock { $0.append(chunk) }
            }
        }
        stderrPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if !chunk.isEmpty {
                stderrBox.withLock { $0.append(chunk) }
            }
        }

        do {
            try process.run()
        } catch {
            stdoutPipe.fileHandleForReading.readabilityHandler = nil
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            throw CommandError.launchFailed(error.localizedDescription)
        }

        let exitStatus: Int32? = await withCheckedContinuation { (continuation: CheckedContinuation<Int32?, Never>) in
            let resultState = Mutex<Bool>(false)

            process.terminationHandler = { finishedProcess in
                let alreadyResumed = resultState.withLock { state -> Bool in
                    let was = state
                    state = true
                    return was
                }
                if !alreadyResumed {
                    continuation.resume(returning: finishedProcess.terminationStatus)
                }
            }

            Task {
                try? await Task.sleep(for: timeout)
                let alreadyResumed = resultState.withLock { state -> Bool in
                    let was = state
                    state = true
                    return was
                }
                if !alreadyResumed {
                    process.terminate()
                    kill(process.processIdentifier, SIGKILL)
                    continuation.resume(returning: nil)
                }
            }
        }

        stdoutPipe.fileHandleForReading.readabilityHandler = nil
        stderrPipe.fileHandleForReading.readabilityHandler = nil

        guard let exitStatus else {
            throw CommandError.timedOut
        }

        // Drain any remaining buffered bytes that arrived after the last readability callback.
        let remainingStdout = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        let remainingStderr = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        if !remainingStdout.isEmpty { stdoutBox.withLock { $0.append(remainingStdout) } }
        if !remainingStderr.isEmpty { stderrBox.withLock { $0.append(remainingStderr) } }

        let stdoutData = stdoutBox.withLock { $0 }
        let stderrData = stderrBox.withLock { $0 }

        guard exitStatus == 0 else {
            let stderrString = String(data: stderrData, encoding: .utf8) ?? ""
            throw CommandError.nonZeroExit(code: exitStatus, stderr: stderrString)
        }

        return String(data: stdoutData, encoding: .utf8) ?? ""
    }
}

/// Minimal `Sendable` box around a value guarded by an `NSLock`, used to safely accumulate
/// bytes read from the readability handlers (which run on background queues) and to coordinate
/// the single-resume race between process completion and timeout.
private final class Mutex<Value>: @unchecked Sendable {
    private var value: Value
    private let lock = NSLock()

    init(_ value: Value) {
        self.value = value
    }

    func withLock<T>(_ body: (inout Value) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body(&value)
    }
}
