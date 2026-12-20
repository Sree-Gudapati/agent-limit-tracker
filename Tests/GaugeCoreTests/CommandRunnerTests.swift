import Testing
@testable import GaugeCore
import Foundation

@Test func capturesStdout() async throws {
    let out = try await ProcessRunner().run(
        executable: URL(filePath: "/bin/sh"), arguments: ["-c", "echo hello"], timeout: .seconds(5))
    #expect(out.trimmingCharacters(in: .whitespacesAndNewlines) == "hello")
}

@Test func throwsTimedOutAndKillsProcess() async throws {
    let start = ContinuousClock.now
    await #expect(throws: CommandError.timedOut) {
        try await ProcessRunner().run(
            executable: URL(filePath: "/bin/sh"), arguments: ["-c", "sleep 30"], timeout: .milliseconds(300))
    }
    #expect(ContinuousClock.now - start < .seconds(3))  // returned promptly, did not wait 30s
}

@Test func throwsNonZeroExitWithStderr() async throws {
    await #expect(throws: CommandError.self) {
        try await ProcessRunner().run(
            executable: URL(filePath: "/bin/sh"), arguments: ["-c", "echo boom >&2; exit 3"], timeout: .seconds(5))
    }
}

@Test func throwsLaunchFailedForMissingExecutable() async throws {
    await #expect(throws: CommandError.self) {
        try await ProcessRunner().run(
            executable: URL(filePath: "/nonexistent/binary"), arguments: [], timeout: .seconds(5))
    }
}

@Test func capturesLargeStdoutAbovePipeBufferWithoutCorruptionOrDeadlock() async throws {
    let lineCount = 5_000
    let script = """
        awk 'BEGIN { for (i = 0; i < \(lineCount); i++) printf "line-%05d-0123456789abcdef0123456789abcdef\\n", i }'
        """
    let out = try await ProcessRunner().run(
        executable: URL(filePath: "/bin/sh"),
        arguments: ["-c", script],
        timeout: .seconds(5)
    )
    let lines = out.split(separator: "\n", omittingEmptySubsequences: false).dropLast()
    #expect(lines.count == lineCount)
    #expect(out.utf8.count > 65_536)
    for (index, line) in lines.enumerated() {
        let expected = String(format: "line-%05d-0123456789abcdef0123456789abcdef", index)
        #expect(line == expected)
    }
}

@Test func drainsLargeInterleavedStdoutAndStderrWithoutDeadlock() async throws {
    let lineCount = 3_000
    let script = """
        awk 'BEGIN {
            for (i = 0; i < \(lineCount); i++) {
                printf "out-%05d-0123456789abcdef0123456789abcdef\\n", i
                printf "err-%05d-0123456789abcdef0123456789abcdef\\n", i > "/dev/stderr"
            }
            exit 2
        }'
        """
    do {
        _ = try await ProcessRunner().run(
            executable: URL(filePath: "/bin/sh"),
            arguments: ["-c", script],
            timeout: .seconds(5)
        )
        Issue.record("Expected nonZeroExit error")
    } catch let CommandError.nonZeroExit(code, stderr) {
        #expect(code == 2)
        #expect(stderr.utf8.count > 65_536)
        let lines = stderr.split(separator: "\n", omittingEmptySubsequences: false).dropLast()
        #expect(lines.count == lineCount)
        for (index, line) in lines.enumerated() {
            let expected = String(format: "err-%05d-0123456789abcdef0123456789abcdef", index)
            #expect(line == expected)
        }
    }
}

@Test func cancelsAndKillsProcessWhenCallerTaskIsCancelled() async throws {
    let start = ContinuousClock.now
    let task = Task {
        try await ProcessRunner().run(
            executable: URL(filePath: "/bin/sh"),
            arguments: ["-c", "sleep 30"],
            timeout: .seconds(30)
        )
    }
    try await Task.sleep(for: .milliseconds(100))
    task.cancel()
    await #expect(throws: CancellationError.self) {
        _ = try await task.value
    }
    #expect(ContinuousClock.now - start < .seconds(3))
}

@Test func runsChildInIsolatedWorkingDirectory() async throws {
    let out = try await ProcessRunner().run(
        executable: URL(filePath: "/bin/sh"),
        arguments: ["-c", "pwd"],
        timeout: .seconds(5)
    )
    let reported = URL(filePath: out.trimmingCharacters(in: .whitespacesAndNewlines))
        .resolvingSymlinksInPath()
    let expected = ProcessRunner.defaultWorkingDirectory().resolvingSymlinksInPath()
    #expect(reported.path == expected.path)
}
