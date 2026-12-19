import Testing
@testable import GaugeCore
import Foundation

private struct FixtureEnvelope: Decodable {
    let result: String
}

private func rawFixture(_ name: String) throws -> String {
    let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures")
        .appendingPathComponent("\(name).json")
    return try String(contentsOf: url, encoding: .utf8)
}

private func fixtureResult(_ name: String) throws -> String {
    let raw = try rawFixture(name)
    let envelope = try JSONDecoder().decode(FixtureEnvelope.self, from: Data(raw.utf8))
    return envelope.result
}

private func utcDate(_ iso: String) -> Date {
    let formatter = ISO8601DateFormatter()
    return formatter.date(from: iso)!
}

private actor RecordingRunner: CommandRunner {
    private(set) var lastExecutable: URL?
    private(set) var lastArguments: [String]?
    private(set) var lastTimeout: Duration?
    private let outcome: Result<String, any Error>

    init(output: String) {
        self.outcome = .success(output)
    }

    init(error: any Error) {
        self.outcome = .failure(error)
    }

    func run(executable: URL, arguments: [String], timeout: Duration) async throws -> String {
        lastExecutable = executable
        lastArguments = arguments
        lastTimeout = timeout
        return try outcome.get()
    }
}

private let ref = utcDate("2026-12-19T08:00:00Z") // Dec 19, 2026 00:00 PST (UTC-8)

@Test func parsesSessionAndWeekAsRemainingNotUsed() throws {
    let buckets = try ClaudeAdapter.parse(result: fixtureResult("claude-usage"), now: ref)

    #expect(buckets.count == 2)
    #expect(buckets[0].id == "session")
    #expect(buckets[0].label == "Session")
    #expect(abs(buckets[0].remainingFraction - 0.62) < 0.001) // 38% used
    #expect(buckets[1].id == "week")
    #expect(buckets[1].label == "This week")
    #expect(abs(buckets[1].remainingFraction - 0.80) < 0.001) // 20% used
}

@Test func parsesResetTimesInStatedTimeZone() throws {
    // Real fixture has hour-only resets: Dec 19 at 7am & 12pm (America/Los_Angeles)
    let realBuckets = try ClaudeAdapter.parse(result: fixtureResult("claude-usage"), now: ref)
    #expect(realBuckets[0].resetsAt == utcDate("2026-12-19T15:00:00Z")) // 7am PST
    #expect(realBuckets[1].resetsAt == utcDate("2026-12-19T20:00:00Z")) // 12pm PST

    // Minute-bearing session reset paired with hour-only week reset
    let mixed = """
    Current session: 43% used · resets Dec 19 at 1:10am (America/Los_Angeles)
    Current week (all models): 14% used · resets Dec 19 at 12pm (America/Los_Angeles)
    """
    let mixedBuckets = try ClaudeAdapter.parse(result: mixed, now: ref)
    #expect(mixedBuckets[0].resetsAt == utcDate("2026-12-19T09:10:00Z")) // 1:10am PST
    #expect(mixedBuckets[1].resetsAt == utcDate("2026-12-19T20:00:00Z")) // 12pm PST
}

@Test func rollsResetYearForwardWhenItWouldBeInThePast() throws {
    let dec31 = utcDate("2026-12-31T23:00:00Z") // Dec 31, 2026 15:00 PST
    let output = """
    Current session: 10% used · resets Jan 2 at 9am (America/Los_Angeles)
    Current week (all models): 20% used · resets Jan 5 at 2:30pm (America/Los_Angeles)
    """
    let buckets = try ClaudeAdapter.parse(result: output, now: dec31)
    #expect(buckets[0].resetsAt == utcDate("2027-01-02T17:00:00Z")) // Jan 2, 2027 9am PST
    #expect(buckets[1].resetsAt == utcDate("2027-01-05T22:30:00Z")) // Jan 5, 2027 2:30pm PST
}

@Test func throwsParseFailedOnApiBillingOutput() throws {
    let apiBilling = try fixtureResult("claude-usage-api-billing")
    #expect(throws: AdapterError.self) {
        try ClaudeAdapter.parse(result: apiBilling, now: ref)
    }
}

@Test func throwsParseFailedWhenOnePercentageLineIsMissing() throws {
    let missingWeek = "Current session: 38% used · resets Dec 19 at 7am (America/Los_Angeles)"
    do {
        _ = try ClaudeAdapter.parse(result: missingWeek, now: ref)
        Issue.record("Expected AdapterError.parseFailed")
    } catch AdapterError.parseFailed {
        // expected
    }
}

@Test func keepsBucketWhenResetStringIsUnparseable() throws {
    let output = """
    Current session: 38% used · resets soonish (America/Los_Angeles)
    Current week (all models): 20% used · resets Dec 19 at 12pm (Not/AZone)
    """
    let buckets = try ClaudeAdapter.parse(result: output, now: ref)
    #expect(buckets.count == 2)
    #expect(buckets[0].id == "session")
    #expect(abs(buckets[0].remainingFraction - 0.62) < 0.001)
    #expect(buckets[0].resetsAt == nil)
    #expect(buckets[1].id == "week")
    #expect(abs(buckets[1].remainingFraction - 0.80) < 0.001)
    #expect(buckets[1].resetsAt == nil)
}

@Test func ignoresContributingUsageBreakdown() throws {
    #expect(try ClaudeAdapter.parse(result: fixtureResult("claude-usage"), now: ref).count == 2)
}

@Test func fetchInvokesClaudeAndWrapsBucketsInSingleUnnamedGroup() async throws {
    let raw = try rawFixture("claude-usage")
    let runner = RecordingRunner(output: raw)
    let executable = URL(filePath: "/usr/local/bin/claude")
    let adapter = ClaudeAdapter(
        runner: runner,
        executable: executable,
        now: { ref }
    )

    #expect(adapter.providerID == "claude")
    #expect(adapter.displayName == "Claude Code")

    let usage = try await adapter.fetch()

    #expect(await runner.lastExecutable == executable)
    #expect(await runner.lastArguments == ["-p", "/usage", "--output-format", "json"])
    #expect(await runner.lastTimeout == .seconds(15))
    #expect(usage.providerID == "claude")
    #expect(usage.fetchedAt == ref)
    #expect(usage.groups.count == 1)
    #expect(usage.groups[0].name == nil)
    #expect(usage.groups[0].buckets.count == 2)
    #expect(usage.groups[0].buckets[0].id == "session")
    #expect(abs(usage.groups[0].buckets[0].remainingFraction - 0.62) < 0.001)
    #expect(usage.groups[0].buckets[1].id == "week")
    #expect(abs(usage.groups[0].buckets[1].remainingFraction - 0.80) < 0.001)
}

@Test func fetchMapsCommandErrorToAdapterErrorCommandFailed() async throws {
    let errors: [CommandError] = [
        .timedOut,
        .nonZeroExit(code: 1, stderr: "boom"),
        .launchFailed("no such file"),
    ]
    for commandError in errors {
        let runner = RecordingRunner(error: commandError)
        let adapter = ClaudeAdapter(runner: runner, executable: URL(filePath: "/bin/claude"))
        do {
            _ = try await adapter.fetch()
            Issue.record("Expected AdapterError.commandFailed for \(commandError)")
        } catch AdapterError.commandFailed {
            // expected
        }
    }
}

@Test func fetchThrowsParseFailedOnInvalidEnvelopeJSON() async throws {
    let runner = RecordingRunner(output: "not json")
    let adapter = ClaudeAdapter(runner: runner, executable: URL(filePath: "/bin/claude"))
    do {
        _ = try await adapter.fetch()
        Issue.record("Expected AdapterError.parseFailed")
    } catch AdapterError.parseFailed {
        // expected
    }
}

@Test func claudeFetchReResolvesExecutableAndMapsResolveErrorToBinaryUnavailable() async throws {
    final class URLBox: @unchecked Sendable {
        private let lock = NSLock()
        private var url: URL?
        func get() -> URL? { lock.withLock { url } }
        func set(_ newValue: URL?) { lock.withLock { url = newValue } }
    }

    let raw = try rawFixture("claude-usage")
    let runner = RecordingRunner(output: raw)
    let resolvedURL = URLBox()
    let updatedURL = URL(filePath: "/opt/homebrew/bin/claude")

    let adapter = ClaudeAdapter(
        runner: runner,
        resolveExecutable: {
            guard let url = resolvedURL.get() else {
                throw ResolveError.notFound("claude")
            }
            return url
        },
        now: { ref }
    )

    do {
        _ = try await adapter.fetch()
        Issue.record("Expected AdapterError.binaryUnavailable")
    } catch AdapterError.binaryUnavailable(let message) {
        #expect(message == "claude binary not found")
    }

    resolvedURL.set(updatedURL)
    let usage = try await adapter.fetch()
    #expect(await runner.lastExecutable == updatedURL)
    #expect(usage.providerID == "claude")
}
