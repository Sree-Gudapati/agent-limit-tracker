import Testing
@testable import GaugeCore
import Foundation

@Test func appendsSamplesAcrossCalls() throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let log = SampleLog(directory: tempDir)
    let now = Date(timeIntervalSince1970: 1_700_000_000)

    let firstSample = Sample(
        timestamp: now,
        providerID: "claude",
        bucketID: "session",
        remainingFraction: 0.5
    )
    try log.append([firstSample], now: now)

    let secondSample = Sample(
        timestamp: now.addingTimeInterval(100),
        providerID: "claude",
        bucketID: "week",
        remainingFraction: 0.75
    )
    try log.append([secondSample], now: now.addingTimeInterval(100))

    let loaded = log.load()
    #expect(loaded.count == 2)
    #expect(loaded[0] == firstSample)
    #expect(loaded[1] == secondSample)
}

@Test func prunesSamplesOlderThanRetention() throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let retention: TimeInterval = 7 * 24 * 3600  // 7 days
    let log = SampleLog(directory: tempDir, retention: retention)

    let baseTime = Date(timeIntervalSince1970: 1_700_000_000)
    let eightDaysOld = baseTime.addingTimeInterval(-8 * 24 * 3600)
    let sixDaysOld = baseTime.addingTimeInterval(-6 * 24 * 3600)
    let recent = baseTime

    let oldSample = Sample(
        timestamp: eightDaysOld,
        providerID: "claude",
        bucketID: "session",
        remainingFraction: 0.5
    )
    let keptSample = Sample(
        timestamp: sixDaysOld,
        providerID: "claude",
        bucketID: "week",
        remainingFraction: 0.75
    )
    let recentSample = Sample(
        timestamp: recent,
        providerID: "claude",
        bucketID: "day",
        remainingFraction: 0.9
    )

    // Insert all three samples by appending them in order
    try log.append([oldSample], now: eightDaysOld)
    try log.append([keptSample], now: sixDaysOld)
    try log.append([recentSample], now: recent)

    // Append again with current time (pruning already occurred when recentSample was appended at baseTime)
    try log.append([], now: baseTime)

    let loaded = log.load()
    #expect(loaded.count == 2)
    #expect(!loaded.contains { $0.timestamp == eightDaysOld })
    #expect(loaded.contains { $0.timestamp == sixDaysOld })
    #expect(loaded.contains { $0.timestamp == recent })
}

@Test func returnsEmptyOnCorruptFile() throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let samplesPath = tempDir.appendingPathComponent("samples.json")

    // Write invalid JSON
    try "{ invalid json ]".write(toFile: samplesPath.path, atomically: true, encoding: .utf8)

    let log = SampleLog(directory: tempDir)
    let loaded = log.load()

    #expect(loaded.isEmpty)
}

@Test func appendCreatesDirectoryIfMissing() throws {
    let baseTempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let nestedDir = baseTempDir.appendingPathComponent("nested/cache")
    defer { try? FileManager.default.removeItem(at: baseTempDir) }

    // Do not pre-create baseTempDir or nestedDir
    let log = SampleLog(directory: nestedDir)
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    let sample = Sample(
        timestamp: now,
        providerID: "claude",
        bucketID: "session",
        remainingFraction: 0.8
    )

    try log.append([sample], now: now)

    let loaded = log.load()
    #expect(loaded == [sample])
}
