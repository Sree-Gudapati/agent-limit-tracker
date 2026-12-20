import Foundation
import Testing
@testable import GaugeCore

@Test func discoversExecutablesAndHistorySeparatelyAndRespectsDisabledAgents() throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: home) }
    let fm = FileManager.default
    try fm.createDirectory(at: home.appendingPathComponent(".claude/projects"), withIntermediateDirectories: true)
    try fm.createDirectory(at: home.appendingPathComponent("agy"), withIntermediateDirectories: true)
    let resolver = BinaryResolver(searchPaths: [home.path])
    let before = AgentDiscovery(resolver: resolver, home: home)
    #expect(before.detected == ["claude"])
    #expect(before.limitIDs.isEmpty)
    for name in ["codex", "claude", "opencode"] {
        let path = home.appendingPathComponent(name).path
        try #require(fm.createFile(atPath: path, contents: Data(), attributes: [.posixPermissions: 0o755]))
    }
    let after = AgentDiscovery(resolver: resolver, home: home, disabled: ["claude"])
    #expect(after.detected == ["codex", "claude", "opencode"])
    #expect(after.adapters().map(\.providerID) == ["codex"])
    let history = TokenHistory.load(home: home, discovery: after)
    #expect(Set(history.counts.keys) == ["codex", "opencode"])
}

@Test func customHarnessReloadsUsageFileAndCanBeDisabled() async throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: home) }
    let file = home.appendingPathComponent("usage.json")
    func write(_ percent: Int) throws {
        try """
        {"limits":[{"label":"Session","remainingPercent":\(percent)}],
         "tokens":[{"timestamp":"2026-12-18T12:00:00Z","count":720}]}
        """.write(to: file, atomically: true, encoding: .utf8)
    }
    try write(123)
    #expect(throws: AgentFileError.self) { try LocalAgent(name: "Example", file: file) }
    try write(42)
    let agent = try LocalAgent(name: "Example", file: file)
    let resolver = BinaryResolver(searchPaths: [])
    let enabled = AgentDiscovery(resolver: resolver, home: home, local: [agent])
    let adapter = try #require(enabled.adapters().first)
    #expect(try await adapter.fetch().tightestBucket?.remainingPercent == 42)
    try write(25)
    #expect(try await adapter.fetch().tightestBucket?.remainingPercent == 25)
    let date = try Date("2026-12-19T12:00:00Z", strategy: .iso8601)
    let history = TokenHistory.load(home: home, now: date, discovery: enabled)
    #expect(history.series(for: agent.id).reduce(0,+) == 720)
    let off = AgentDiscovery(resolver: resolver, home: home, disabled: [agent.id], local: [agent])
    #expect(off.adapters().isEmpty)
    #expect(TokenHistory.load(home: home, discovery: off).counts.isEmpty)
}
