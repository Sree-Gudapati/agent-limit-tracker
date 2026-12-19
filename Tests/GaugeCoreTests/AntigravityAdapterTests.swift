import Testing
@testable import GaugeCore
import Foundation

private func fixtureData(_ name: String) throws -> Data {
    let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures")
        .appendingPathComponent("\(name).json")
    return try Data(contentsOf: url)
}

private func utcDate(year: Int, month: Int, day: Int, hour: Int, minute: Int, second: Int) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let components = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
    return calendar.date(from: components)!
}

private actor StubCommandRunner: CommandRunner {
    private let result: Result<String, Error>
    private(set) var recordedCalls: [(executable: URL, arguments: [String], timeout: Duration)] = []

    init(result: Result<String, Error>) {
        self.result = result
    }

    func run(executable: URL, arguments: [String], timeout: Duration) async throws -> String {
        recordedCalls.append((executable, arguments, timeout))
        return try result.get()
    }
}

@Test func decodesBothBucketsWithRemainingFractionPassedThrough() throws {
    let groups = try AntigravityAdapter.parse(json: fixtureData("agy-usage"))
    #expect(groups.count == 1)
    #expect(groups[0].name == "Gemini Models")
    #expect(groups[0].buckets.map(\.id) == ["gemini-weekly", "gemini-5h"])
    #expect(abs(groups[0].buckets[0].remainingFraction - 0.8568445444107056) < 1e-12)
    #expect(abs(groups[0].buckets[1].remainingFraction - 0.8510462641716003) < 1e-12)
}

@Test func parsesIso8601ResetTimes() throws {
    let groups = try AntigravityAdapter.parse(json: fixtureData("agy-usage"))
    #expect(groups[0].buckets[0].resetsAt == utcDate(year: 2026, month: 12, day: 26, hour: 4, minute: 55, second: 55))
    #expect(groups[0].buckets[1].resetsAt == utcDate(year: 2026, month: 12, day: 19, hour: 14, minute: 55, second: 55))
}

@Test func preservesAllGroupsNotJustFirst() throws {
    let groups = try AntigravityAdapter.parse(json: fixtureData("agy-usage-multigroup"))
    #expect(groups.count == 2)
    #expect(groups.map(\.name) == ["Gemini Models", "Claude Models"])
    #expect(groups[0].buckets.map(\.id) == ["gemini-weekly", "gemini-5h"])
    #expect(groups[1].buckets.map(\.id) == ["claude-weekly", "claude-5h"])
    #expect(abs(groups[1].buckets[0].remainingFraction - 0.428422) < 1e-9)
    #expect(abs(groups[1].buckets[1].remainingFraction - 0.425523) < 1e-9)
}

@Test func mapsWindowToHumanLabelWithRawFallback() throws {
    let groups = try AntigravityAdapter.parse(json: fixtureData("agy-usage"))
    #expect(groups[0].buckets.map(\.label) == ["This week", "5 hours"])

    let unknownWindowJSON = Data("""
    {
      "command": {
        "name": "usage",
        "data": {
          "groups": [
            {
              "name": "Other",
              "buckets": [
                {
                  "id": "custom-daily",
                  "window": "daily",
                  "remaining_fraction": 0.5,
                  "reset_time": "2026-12-20T00:00:00Z"
                }
              ]
            }
          ]
        }
      }
    }
    """.utf8)
    let customGroups = try AntigravityAdapter.parse(json: unknownWindowJSON)
    #expect(customGroups[0].buckets[0].label == "daily")
}

@Test func throwsOnTruncatedJson() throws {
    let data = try fixtureData("agy-usage-truncated")
    do {
        _ = try AntigravityAdapter.parse(json: data)
        Issue.record("Expected AdapterError.parseFailed")
    } catch let error as AdapterError {
        guard case .parseFailed = error else {
            Issue.record("Expected .parseFailed, got \(error)")
            return
        }
    }
}

@Test func throwsWhenGroupsKeyMissing() throws {
    let missingGroupsJSON = Data("""
    {
      "status": "SUCCESS",
      "command": {
        "name": "usage",
        "data": {
          "description": "No groups key here"
        }
      }
    }
    """.utf8)
    do {
        _ = try AntigravityAdapter.parse(json: missingGroupsJSON)
        Issue.record("Expected AdapterError.parseFailed")
    } catch let error as AdapterError {
        guard case .parseFailed = error else {
            Issue.record("Expected .parseFailed, got \(error)")
            return
        }
    }
}

@Test func keepsBucketWithNilResetsAtWhenResetTimeUnparseable() throws {
    let badResetJSON = Data("""
    {
      "command": {
        "data": {
          "groups": [
            {
              "name": "Gemini Models",
              "buckets": [
                {
                  "id": "gemini-5h",
                  "window": "5h",
                  "remaining_fraction": 0.75,
                  "reset_time": "not-a-timestamp"
                }
              ]
            }
          ]
        }
      }
    }
    """.utf8)
    let groups = try AntigravityAdapter.parse(json: badResetJSON)
    #expect(groups[0].buckets[0].remainingFraction == 0.75)
    #expect(groups[0].buckets[0].resetsAt == nil)
}

@Test func fetchRunsAgyUsageJsonAndReturnsProviderUsage() async throws {
    let jsonString = try String(decoding: fixtureData("agy-usage"), as: UTF8.self)
    let runner = StubCommandRunner(result: .success(jsonString))
    let executable = URL(filePath: "/usr/local/bin/agy")
    let adapter = AntigravityAdapter(runner: runner, executable: executable)

    #expect(adapter.providerID == "antigravity")
    #expect(adapter.displayName == "Antigravity")

    let usage = try await adapter.fetch()
    #expect(usage.providerID == "antigravity")
    #expect(usage.groups.count == 1)
    #expect(usage.groups[0].buckets.map(\.id) == ["gemini-weekly", "gemini-5h"])

    let calls = await runner.recordedCalls
    #expect(calls.count == 1)
    #expect(calls[0].executable == executable)
    #expect(calls[0].arguments == ["usage", "--json"])
    #expect(calls[0].timeout == .seconds(15))
}

@Test func fetchMapsCommandErrorToCommandFailed() async throws {
    let runner = StubCommandRunner(result: .failure(CommandError.nonZeroExit(code: 1, stderr: "auth error")))
    let adapter = AntigravityAdapter(runner: runner, executable: URL(filePath: "/usr/local/bin/agy"))

    do {
        _ = try await adapter.fetch()
        Issue.record("Expected AdapterError.commandFailed")
    } catch let error as AdapterError {
        if case .commandFailed = error {
            // expected
        } else {
            Issue.record("Expected .commandFailed, got \(error)")
        }
    }
}

@Test func antigravityFetchReResolvesExecutableAndMapsResolveErrorToBinaryUnavailable() async throws {
    final class URLBox: @unchecked Sendable {
        private let lock = NSLock()
        private var url: URL?
        func get() -> URL? { lock.withLock { url } }
        func set(_ newValue: URL?) { lock.withLock { url = newValue } }
    }

    let jsonString = try String(decoding: fixtureData("agy-usage"), as: UTF8.self)
    let runner = StubCommandRunner(result: .success(jsonString))
    let resolvedURL = URLBox()
    let updatedURL = URL(filePath: "/opt/homebrew/bin/agy")

    let adapter = AntigravityAdapter(
        runner: runner,
        resolveExecutable: {
            guard let url = resolvedURL.get() else {
                throw ResolveError.notFound("agy")
            }
            return url
        }
    )

    do {
        _ = try await adapter.fetch()
        Issue.record("Expected AdapterError.binaryUnavailable")
    } catch AdapterError.binaryUnavailable(let message) {
        #expect(message == "agy binary not found")
    }

    resolvedURL.set(updatedURL)
    let usage = try await adapter.fetch()
    let calls = await runner.recordedCalls
    #expect(calls.count == 1)
    #expect(calls[0].executable == updatedURL)
    #expect(usage.providerID == "antigravity")
}
