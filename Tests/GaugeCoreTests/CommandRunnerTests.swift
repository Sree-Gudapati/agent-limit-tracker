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
