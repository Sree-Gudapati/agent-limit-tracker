import Testing
@testable import GaugeCore
import Foundation

@Test func roundTripsSnapshotThroughDisk() throws {
    let tempDir = try FileManager.default.url(
        for: .itemReplacementDirectory,
        in: .userDomainMask,
        appropriateFor: FileManager.default.temporaryDirectory,
        create: true
    )
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let cache = UsageCache(directory: tempDir)

    let resetDate = Date(timeIntervalSince1970: 1_700_000_000)
    let snapshot: [String: ProviderUsage] = [
        "claude": ProviderUsage(
            providerID: "claude",
            groups: [
                BucketGroup(
                    name: "Session",
                    buckets: [
                        Bucket(id: "session", label: "Session", remainingFraction: 0.75, resetsAt: resetDate),
                    ]
                ),
            ],
            fetchedAt: Date(timeIntervalSince1970: 1_700_000_100)
        ),
        "antigravity": ProviderUsage(
            providerID: "antigravity",
            groups: [
                BucketGroup(
                    name: nil,
                    buckets: [
                        Bucket(id: "daily", label: "Daily", remainingFraction: 0.5, resetsAt: nil),
                    ]
                ),
            ],
            fetchedAt: Date(timeIntervalSince1970: 1_700_000_200)
        ),
    ]

    try cache.save(snapshot)
    let loaded = cache.load()

    #expect(loaded == snapshot)
}

@Test func returnsEmptyWhenFileAbsent() throws {
    let tempDir = try FileManager.default.url(
        for: .itemReplacementDirectory,
        in: .userDomainMask,
        appropriateFor: FileManager.default.temporaryDirectory,
        create: true
    )
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let cache = UsageCache(directory: tempDir)
    let loaded = cache.load()

    #expect(loaded.isEmpty)
}

@Test func returnsEmptyOnCorruptFileRatherThanThrowing() throws {
    let tempDir = try FileManager.default.url(
        for: .itemReplacementDirectory,
        in: .userDomainMask,
        appropriateFor: FileManager.default.temporaryDirectory,
        create: true
    )
    defer { try? FileManager.default.removeItem(at: tempDir) }

    // Write invalid JSON to the cache file
    let cacheFile = tempDir.appendingPathComponent("usage-cache.json")
    try "invalid json {{{".write(to: cacheFile, atomically: true, encoding: .utf8)

    let cache = UsageCache(directory: tempDir)
    let loaded = cache.load()

    #expect(loaded.isEmpty)
}

@Test func createsDirectoryIfMissing() throws {
    let tempDir = try FileManager.default.url(
        for: .itemReplacementDirectory,
        in: .userDomainMask,
        appropriateFor: FileManager.default.temporaryDirectory,
        create: true
    )
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let missingDir = tempDir.appendingPathComponent("nested/cache/dir")
    #expect(!FileManager.default.fileExists(atPath: missingDir.path))

    let cache = UsageCache(directory: missingDir)
    let snapshot: [String: ProviderUsage] = [
        "claude": ProviderUsage(
            providerID: "claude",
            groups: [],
            fetchedAt: .now
        ),
    ]

    try cache.save(snapshot)

    #expect(FileManager.default.fileExists(atPath: missingDir.path))
}
