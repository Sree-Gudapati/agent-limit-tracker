import Foundation
import Testing
@testable import GaugeCore

struct CodexAdapterTests {
    @Test func readsWindowsAndIgnoresNotifications() throws {
        let usage = try CodexAdapter().parse("""
        {"id":1,"result":{}}
        {"method":"remoteControl/status/changed"}
        {"id":2,"result":{"rateLimits":{"primary":{"usedPercent":75,"windowDurationMins":300,"resetsAt":1800000000},"secondary":{"usedPercent":92,"windowDurationMins":10080}}}}
        """)
        let buckets = usage.groups[0].buckets
        #expect(buckets.map(\.label) == ["5 hours", "Weekly"])
        #expect(buckets[0].resetsAt == Date(timeIntervalSince1970: 1800000000))
        #expect(buckets[0].severity == .warning)
        #expect(usage.tightestBucket?.remainingFraction == 0.08)
    }

    @Test func missingWindowsDoNotShowFullQuota() {
        #expect(throws: AdapterError.self) {
            try CodexAdapter().parse(#"{"id":2,"result":{"rateLimits":{"primary":null}}}"#)
        }
    }

    @Test func waitsForReplyBeforeClosingInput() async throws {
        let script = """
        read -r init && read -r ready && read -r query || exit 1
        case "$query" in *account/rateLimits/read*) ;; *) exit 2 ;; esac
        echo '{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":10}}}}'
        cat >/dev/null
        """
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("codex")
        try ("#!/bin/sh\n" + script).write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        let usage = try await CodexAdapter(resolver: BinaryResolver(searchPaths: [dir.path])).fetch()
        #expect(usage.tightestBucket?.remainingFraction == 0.9)
    }

    @Test func promptsForLogin() {
        #expect(throws: AdapterError.commandFailed("Run codex login and sign in with ChatGPT")) {
            try CodexAdapter().parse(#"{"id":2,"error":{"message":"codex account authentication required to read rate limits"}}"#)
        }
    }
}
