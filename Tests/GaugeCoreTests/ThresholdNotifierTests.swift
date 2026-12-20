import Testing
@testable import GaugeCore
import Foundation

private func bucket(id: String = "session", label: String = "Session", fraction: Double, resetsAt: Date? = nil) -> Bucket {
    Bucket(id: id, label: label, remainingFraction: fraction, resetsAt: resetsAt)
}

private func usage(providerID: String = "claude", buckets: [Bucket]) -> ProviderUsage {
    ProviderUsage(providerID: providerID, groups: [BucketGroup(name: nil, buckets: buckets)], fetchedAt: .now)
}

private func tempDirectory() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("ThresholdNotifierTests-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Test func firesWarningWhenCrossingTwentyFivePercent() {
    let now = Date()
    let providerUsage = usage(buckets: [bucket(fraction: 0.20, resetsAt: now.addingTimeInterval(3600))])
    let result = ThresholdNotifier.evaluate(
        usage: ["claude": providerUsage],
        displayNames: ["claude": "Claude Code"],
        fired: [],
        now: now
    )
    #expect(result.count == 1)
    #expect(result.first?.key.threshold == Severity.warningThreshold)
}

@Test func firesOnlyMostSevereWhenBothThresholdsCrossedAtOnce() {
    let now = Date()
    // Fraction dropped straight from 0.35 (normal) to 0.08 (critical) in one fetch interval.
    let providerUsage = usage(buckets: [bucket(fraction: 0.08, resetsAt: now.addingTimeInterval(3600))])
    let result = ThresholdNotifier.evaluate(
        usage: ["claude": providerUsage],
        displayNames: ["claude": "Claude Code"],
        fired: [],
        now: now
    )
    #expect(result.count == 1)
    #expect(result.first?.key.threshold == Severity.criticalThreshold)
}

@Test func doesNotRefireForSameWindow() {
    let now = Date()
    let resetsAt = now.addingTimeInterval(3600)
    let providerUsage = usage(buckets: [bucket(fraction: 0.08, resetsAt: resetsAt)])
    let key = NotificationKey(providerID: "claude", bucketID: "session", resetsAt: resetsAt, threshold: Severity.criticalThreshold)
    let result = ThresholdNotifier.evaluate(
        usage: ["claude": providerUsage],
        displayNames: ["claude": "Claude Code"],
        fired: [key],
        now: now
    )
    #expect(result.isEmpty)
}

@Test func refiresAfterWindowRollsOver() {
    let now = Date()
    let oldReset = now.addingTimeInterval(-60)
    let newReset = now.addingTimeInterval(3600)
    let providerUsage = usage(buckets: [bucket(fraction: 0.08, resetsAt: newReset)])
    let staleKey = NotificationKey(providerID: "claude", bucketID: "session", resetsAt: oldReset, threshold: Severity.criticalThreshold)
    let result = ThresholdNotifier.evaluate(
        usage: ["claude": providerUsage],
        displayNames: ["claude": "Claude Code"],
        fired: [staleKey],
        now: now
    )
    #expect(result.count == 1)
    #expect(result.first?.key.resetsAt == newReset)
}

@Test func firesForBucketAlreadyLowAtFirstLaunch() {
    let now = Date()
    let providerUsage = usage(providerID: "antigravity", buckets: [bucket(fraction: 0.08, resetsAt: now.addingTimeInterval(3600))])
    let result = ThresholdNotifier.evaluate(
        usage: ["antigravity": providerUsage],
        displayNames: ["antigravity": "Antigravity"],
        fired: [],
        now: now
    )
    #expect(result.count == 1)
    #expect(result.first?.key.threshold == Severity.criticalThreshold)
}

@Test func producesNoNotificationsForProviderWithNoUsage() {
    let now = Date()
    let result = ThresholdNotifier.evaluate(
        usage: [:],
        displayNames: ["claude": "Claude Code"],
        fired: [],
        now: now
    )
    #expect(result.isEmpty)
}

@Test func bodyIncludesPercentageAndResetTime() throws {
    let now = Date()
    let resetsAt = now.addingTimeInterval(41 * 60)
    let providerUsage = usage(buckets: [bucket(fraction: 0.09, resetsAt: resetsAt)])
    let result = ThresholdNotifier.evaluate(
        usage: ["claude": providerUsage],
        displayNames: ["claude": "Claude Code"],
        fired: [],
        now: now
    )
    let n = try #require(result.first)
    #expect(n.body.contains("9%"))
    #expect(n.body.contains("41m"))
}

@Test func bodyUsesResetFormatterForCompoundDurationAndPastDates() throws {
    let now = Date(timeIntervalSince1970: 1_766_100_000)
    let compound = ThresholdNotifier.evaluate(
        usage: ["claude": usage(buckets: [bucket(id: "session", fraction: 0.09, resetsAt: now.addingTimeInterval(2 * 3600 + 20 * 60))])],
        displayNames: ["claude": "Claude Code"],
        fired: [],
        now: now
    )
    #expect(try #require(compound.first).body == "9% left — resets in 2h 20m")

    let past = ThresholdNotifier.evaluate(
        usage: ["claude": usage(buckets: [bucket(id: "session", fraction: 0.09, resetsAt: now.addingTimeInterval(-60))])],
        displayNames: ["claude": "Claude Code"],
        fired: [],
        now: now
    )
    #expect(try #require(past.first).body == "9% left — resets now")
}

@Test func titleCombinesDisplayNameAndBucketLabel() throws {
    let now = Date()
    let providerUsage = usage(buckets: [bucket(label: "Session", fraction: 0.08, resetsAt: now.addingTimeInterval(60))])
    let result = ThresholdNotifier.evaluate(
        usage: ["claude": providerUsage],
        displayNames: ["claude": "Claude Code"],
        fired: [],
        now: now
    )
    let n = try #require(result.first)
    #expect(n.title.contains("Claude Code"))
    #expect(n.title.contains("Session"))
}

@Test func prunesFiredKeysWithPastResetTimes() throws {
    let directory = tempDirectory()
    let notifier = ThresholdNotifier(directory: directory)
    let now = Date()
    let pastKey = NotificationKey(providerID: "claude", bucketID: "session", resetsAt: now.addingTimeInterval(-3600), threshold: Severity.criticalThreshold)
    let futureKey = NotificationKey(providerID: "claude", bucketID: "week", resetsAt: now.addingTimeInterval(3600), threshold: Severity.warningThreshold)

    try notifier.recordFired([pastKey, futureKey], now: now)

    let loaded = notifier.loadFired()
    #expect(!loaded.contains(pastKey))
    #expect(loaded.contains(futureKey))
}

@Test func recordFiredPersistsAcrossInstances() throws {
    let directory = tempDirectory()
    let notifier = ThresholdNotifier(directory: directory)
    let now = Date()
    let key = NotificationKey(providerID: "claude", bucketID: "session", resetsAt: now.addingTimeInterval(3600), threshold: Severity.criticalThreshold)

    try notifier.recordFired([key], now: now)

    let reloaded = ThresholdNotifier(directory: directory)
    #expect(reloaded.loadFired().contains(key))
}

@Test func loadFiredReturnsEmptySetWhenFileMissing() {
    let directory = tempDirectory()
    let notifier = ThresholdNotifier(directory: directory)
    #expect(notifier.loadFired().isEmpty)
}

@Test func loadFiredReturnsEmptySetWhenFileCorrupt() throws {
    let directory = tempDirectory()
    let fileURL = directory.appendingPathComponent("fired-notifications.json")
    try "not valid json".data(using: .utf8)?.write(to: fileURL)
    let notifier = ThresholdNotifier(directory: directory)
    #expect(notifier.loadFired().isEmpty)
}

@Test func preferencesMasterToggleSuppressesAllNotifications() {
    let now = Date()
    let providerUsage = usage(buckets: [bucket(fraction: 0.05, resetsAt: now.addingTimeInterval(3600))])
    let result = ThresholdNotifier.evaluate(
        usage: ["claude": providerUsage],
        displayNames: ["claude": "Claude Code"],
        fired: [],
        now: now,
        preferences: NotificationPreferences(isEnabled: false)
    )
    #expect(result.isEmpty)
}

@Test func preferencesRespectWarningAndCriticalToggles() {
    let now = Date()
    let resetsAt = now.addingTimeInterval(3600)

    let warningBucket = usage(buckets: [bucket(fraction: 0.20, resetsAt: resetsAt)])
    let noWarnings = ThresholdNotifier.evaluate(
        usage: ["claude": warningBucket],
        displayNames: ["claude": "Claude Code"],
        fired: [],
        now: now,
        preferences: NotificationPreferences(warningEnabled: false, criticalEnabled: true)
    )
    #expect(noWarnings.isEmpty)

    let criticalBucket = usage(buckets: [bucket(fraction: 0.05, resetsAt: resetsAt)])
    let stillFiresCritical = ThresholdNotifier.evaluate(
        usage: ["claude": criticalBucket],
        displayNames: ["claude": "Claude Code"],
        fired: [],
        now: now,
        preferences: NotificationPreferences(warningEnabled: false, criticalEnabled: true)
    )
    #expect(stillFiresCritical.count == 1)
    #expect(stillFiresCritical.first?.key.threshold == Severity.criticalThreshold)

    let warningOnlyFallback = ThresholdNotifier.evaluate(
        usage: ["claude": criticalBucket],
        displayNames: ["claude": "Claude Code"],
        fired: [],
        now: now,
        preferences: NotificationPreferences(warningEnabled: true, criticalEnabled: false)
    )
    #expect(warningOnlyFallback.count == 1)
    #expect(warningOnlyFallback.first?.key.threshold == Severity.warningThreshold)
}

@Test func preferencesUseCustomThresholdsAndClampOrdering() {
    let now = Date()
    let resetsAt = now.addingTimeInterval(3600)
    let custom = NotificationPreferences(warningThreshold: 0.40, criticalThreshold: 0.15)

    let warningResult = ThresholdNotifier.evaluate(
        usage: ["claude": usage(buckets: [bucket(fraction: 0.35, resetsAt: resetsAt)])],
        displayNames: ["claude": "Claude Code"],
        fired: [],
        now: now,
        preferences: custom
    )
    #expect(warningResult.count == 1)
    #expect(warningResult.first?.key.threshold == 0.40)

    let criticalResult = ThresholdNotifier.evaluate(
        usage: ["claude": usage(buckets: [bucket(fraction: 0.12, resetsAt: resetsAt)])],
        displayNames: ["claude": "Claude Code"],
        fired: [],
        now: now,
        preferences: custom
    )
    #expect(criticalResult.count == 1)
    #expect(criticalResult.first?.key.threshold == 0.15)

    let inverted = NotificationPreferences(warningThreshold: 0.10, criticalThreshold: 0.50)
    #expect(inverted.criticalThreshold < inverted.warningThreshold)
}
