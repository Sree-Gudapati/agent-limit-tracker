import Foundation
import SQLite3
import Testing
@testable import GaugeCore

private func fixtureHome() throws -> URL {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    for path in [".claude/projects/example", ".codex/sessions", ".gemini/antigravity-cli/conversations", ".local/share/opencode"] {
        try FileManager.default.createDirectory(at: home.appendingPathComponent(path), withIntermediateDirectories: true)
    }
    return home
}

private func database(_ path: URL, sql: String) throws {
    var db: OpaquePointer?
    defer { sqlite3_close(db) }
    try #require(sqlite3_open(path.path, &db) == SQLITE_OK)
    try #require(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
}

@Test func localTokenHistoryAddsDailyCountsOncePerAgent() throws {
    let home = try fixtureHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    let claude = """
    {"type":"assistant","timestamp":"2023-11-14T17:00:00.500Z","message":{"id":"a","usage":{"input_tokens":5,"output_tokens":4,"cache_creation_input_tokens":1,"cache_read_input_tokens":10}}}
    """
    try """
    \(claude)
    \(claude)
    {"type":"assistant","timestamp":"2023-11-07T17:00:00Z","message":{"id":"old","usage":{"input_tokens":999}}}
    {"type":"assistant","timestamp":"2023-11-15T17:00:00Z","message":{"id":"future","usage":{"input_tokens":999}}}
    """.write(to: home.appendingPathComponent(".claude/projects/example/a.jsonl"), atomically: true, encoding: .utf8)
    try """
    {"timestamp":"2023-11-13T16:00:00Z","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":30}}}}
    {"timestamp":"2023-11-14T17:00:00Z","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":30}}}}
    {"timestamp":"2023-11-14T17:00:01Z","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":40}}}}
    {"payload":{"type":"token_count"
    """.write(to: home.appendingPathComponent(".codex/sessions/b.jsonl"), atomically: true, encoding: .utf8)

    // Timestamp 1700000000. Usage: 10 input, 8 output, 3 cache write, 4 read.
    // The model identifier and five thinking tokens must not be added again.
    try database(home.appendingPathComponent(".gemini/antigravity-cli/conversations/c.db"), sql: """
    CREATE TABLE steps(idx INTEGER, metadata BLOB);
    INSERT INTO steps VALUES(1, X'0A060880E2CFAA06');
    CREATE TABLE gen_metadata(idx INTEGER, data BLOB);
    INSERT INTO gen_metadata VALUES(1, X'0A0E220C0806100A1808200328044805120101');
    INSERT INTO gen_metadata VALUES(2, X'0AFFFFFF');
    """)
    try database(home.appendingPathComponent(".local/share/opencode/opencode.db"), sql: """
    CREATE TABLE session_message(time_created INTEGER, data TEXT);
    INSERT INTO session_message VALUES(1700000000000, '{"tokens":{"input":5,"output":2,"reasoning":1,"cache":{"read":2,"write":1}}}');
    """)
    let history = TokenHistory.load(home: home, now: now, calendar: calendar)
    #expect(history.incomplete.isEmpty)
    #expect(history.series(for: "claude").last == 20)
    #expect(history.series(for: "codex").suffix(2) == [30, 10])
    #expect(history.series(for: "antigravity").last == 25)
    #expect(history.series(for: "opencode").last == 11)
    #expect(history.series(for: nil) == [0, 0, 0, 0, 0, 30, 66])
}

@Test func tokenHistoryHandlesMissingLogsAndUnreadableDatabase() throws {
    let home = try fixtureHome()
    defer { try? FileManager.default.removeItem(at: home) }
    try Data("invalid".utf8).write(to: home.appendingPathComponent(".gemini/antigravity-cli/conversations/c.db"))
    let history = TokenHistory.load(home: home)
    #expect(history.incomplete == ["antigravity"])
    #expect(history.counts["opencode"] == nil)
    #expect(history.series(for: nil) == Array(repeating: 0, count: 7))
}

@Test func activityIsAttributedToProviderAndModelWithKindBreakdown() throws {
    let home = try fixtureHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    try """
    {"type":"assistant","timestamp":"2023-11-14T17:00:00Z","message":{"id":"a","model":"claude-opus","usage":{"input_tokens":5,"output_tokens":4,"cache_creation_input_tokens":1,"cache_read_input_tokens":10}}}
    """.write(to: home.appendingPathComponent(".claude/projects/example/a.jsonl"), atomically: true, encoding: .utf8)
    // Cached input is part of input_tokens and reasoning is part of output_tokens.
    try """
    {"timestamp":"2023-11-14T16:00:00Z","type":"turn_context","payload":{"model":"gpt-codex"}}
    {"timestamp":"2023-11-14T16:00:01Z","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":100,"cached_input_tokens":60,"output_tokens":20,"reasoning_output_tokens":5,"total_tokens":120}}}}
    {"timestamp":"2023-11-14T16:00:02Z","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":100,"cached_input_tokens":60,"output_tokens":20,"reasoning_output_tokens":5,"total_tokens":120}}}}
    {"timestamp":"2023-11-14T16:00:03Z","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":150,"cached_input_tokens":100,"output_tokens":30,"reasoning_output_tokens":8,"total_tokens":180}}}}
    """.write(to: home.appendingPathComponent(".codex/sessions/b.jsonl"), atomically: true, encoding: .utf8)
    try database(home.appendingPathComponent(".local/share/opencode/opencode.db"), sql: """
    CREATE TABLE session_message(time_created INTEGER, data TEXT);
    INSERT INTO session_message VALUES(1700000000000, '{"model":{"providerID":"claude-agent","id":"opus"},"tokens":{"input":5,"output":2,"reasoning":1,"cache":{"read":100,"write":1}}}');
    INSERT INTO session_message VALUES(1700000000000, '{"model":{"providerID":"openai","id":"gpt-x"},"tokens":{"input":7,"output":3,"reasoning":0,"cache":{"read":0,"write":0}}}');
    INSERT INTO session_message VALUES(1700000000000, '{"tokens":{"input":1,"output":0,"reasoning":0,"cache":{"read":0,"write":0}}}');
    """)
    let history = TokenHistory.load(home: home, now: now, calendar: calendar)
    #expect(history.incomplete.isEmpty)

    let claude = try #require(history.breakdowns(harness: "claude").last)
    #expect(claude == TokenBreakdown(input: 5, output: 4, cacheRead: 10, cacheWrite: 1))
    #expect(claude.excludingCache == 9)

    let codex = try #require(history.breakdowns(harness: "codex").last)
    #expect(codex == TokenBreakdown(input: 50, output: 22, reasoning: 8, cacheRead: 100))
    #expect(codex.total == 180)
    #expect(history.models(harness: "codex", includingCache: true).map(\.name) == ["gpt-codex"])

    // OpenCode traffic lands under the provider that served it, next to direct use.
    #expect(history.providers == ["anthropic", "openai", "unknown"])
    #expect(history.breakdowns(harness: "opencode", provider: "anthropic").last?.total == 109)
    #expect(history.breakdowns(provider: "anthropic").last?.excludingCache == 9 + 8)
    #expect(history.breakdowns(provider: "openai").last?.excludingCache == 80 + 10)
    #expect(history.models(harness: "opencode", includingCache: false).map(\.name) == ["gpt-x", "opus", "Unknown model"])
    #expect(history.series(for: "opencode").last == 109 + 10 + 1)
}

@Test func legacyOpenCodeMessagesKeepTopLevelProvider() throws {
    let home = try fixtureHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    try database(home.appendingPathComponent(".local/share/opencode/opencode.db"), sql: """
    CREATE TABLE message(time_created INTEGER, data TEXT);
    INSERT INTO message VALUES(1700000000000, '{"providerID":"google","modelID":"gemini-pro","tokens":{"input":4,"output":1,"reasoning":0,"cache":{"read":0,"write":0}}}');
    """)
    let history = TokenHistory.load(home: home, now: now)
    #expect(history.breakdowns(provider: "google").last?.total == 5)
    #expect(history.models(provider: "google", includingCache: true).first?.name == "gemini-pro")
}

@Test func customActivityFileSplitsKindsAndKeepsLegacyCounts() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appendingPathComponent("usage.json")
    try """
    {"tokens":[{"timestamp":"2023-11-14T17:00:00Z","count":7}],
     "activity":[{"timestamp":"2023-11-14T17:00:00Z","provider":"Anthropic","model":"claude-sonnet",
                  "inputTokens":10,"outputTokens":4,"cacheReadTokens":50},
                 {"timestamp":"2023-11-14T17:00:00Z","count":20,"outputTokens":5}]}
    """.write(to: file, atomically: true, encoding: .utf8)
    let agent = try LocalAgent(name: "Runner", file: file)
    #expect(agent.hasTokens)
    let discovery = AgentDiscovery(resolver: BinaryResolver(searchPaths: []), home: directory, local: [agent])
    let history = TokenHistory.load(home: directory, now: Date(timeIntervalSince1970: 1_700_000_000), discovery: discovery)
    let day = try #require(history.breakdowns(harness: agent.id).last)
    #expect(day == TokenBreakdown(input: 10, output: 9, cacheRead: 50, unclassified: 22))
    #expect(history.breakdowns(harness: agent.id, provider: "anthropic").last?.total == 64)
    #expect(history.breakdowns(harness: agent.id, provider: "unknown").last?.total == 27)

    try """
    {"activity":[{"timestamp":"2023-11-14T17:00:00Z","count":2,"inputTokens":5}]}
    """.write(to: file, atomically: true, encoding: .utf8)
    #expect(throws: (any Error).self) { try LocalAgent(name: "Runner", file: file) }
}

@Test func providerNamesAndCapabilitiesAreNormalized() {
    #expect(ActivityProvider.normalize("claude-agent") == "anthropic")
    #expect(ActivityProvider.normalize(" OpenAI ") == "openai")
    #expect(ActivityProvider.normalize(nil) == "unknown")
    #expect(ActivityProvider.displayName(for: "opencode") == "OpenCode Zen")
    #expect(HarnessCapabilities.of("opencode").summary == "Activity by provider and model")
    #expect(HarnessCapabilities.of("claude").summary == "Plan limits · Activity by model")
    #expect(HarnessCapabilities.of("antigravity").summary == "Plan limits · Activity")
    #expect(HarnessCapabilities.of("cursor").summary == "No activity source")
}
