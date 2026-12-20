import Testing
@testable import GaugeCore
import Foundation

private struct StubAdapter: UsageAdapter {
    let providerID: String
    let displayName: String
    let delay: Duration?
    let handler: @Sendable () async throws -> ProviderUsage

    init(
        providerID: String,
        displayName: String? = nil,
        delay: Duration? = nil,
        handler: @escaping @Sendable () async throws -> ProviderUsage
    ) {
        self.providerID = providerID
        self.displayName = displayName ?? providerID
        self.delay = delay
        self.handler = handler
    }

    func fetch() async throws -> ProviderUsage {
        if let delay {
            try await Task.sleep(for: delay)
        }
        return try await handler()
    }
}

private final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) {
        self.value = value
    }

    func get() -> Value {
        lock.withLock { value }
    }

    func set(_ newValue: Value) {
        lock.withLock { value = newValue }
    }

    func mutate(_ transform: (inout Value) -> Void) {
        lock.withLock { transform(&value) }
    }
}

private func makeTempDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("UsageCoordinatorTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func makeUsage(
    providerID: String,
    buckets: [Bucket],
    groupName: String? = nil,
    fetchedAt: Date = Date(timeIntervalSince1970: 1_700_000_000)
) -> ProviderUsage {
    ProviderUsage(
        providerID: providerID,
        groups: [BucketGroup(name: groupName, buckets: buckets)],
        fetchedAt: fetchedAt
    )
}

@MainActor
@Test func oneFailingAdapterDoesNotPreventTheOtherRendering() async throws {
    let dir = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    let antigravityUsage = makeUsage(
        providerID: "antigravity",
        buckets: [Bucket(id: "5h", label: "5 hours", remainingFraction: 0.72, resetsAt: nil)]
    )

    let coordinator = UsageCoordinator(
        adapters: [
            StubAdapter(providerID: "claude", displayName: "Claude Code") {
                throw AdapterError.commandFailed("CLI exited 1")
            },
            StubAdapter(providerID: "antigravity", displayName: "Antigravity") {
                antigravityUsage
            },
        ],
        cache: UsageCache(directory: dir),
        sampleLog: SampleLog(directory: dir),
        notifier: ThresholdNotifier(directory: dir),
        deliver: { Set($0.map(\.key)) },
        now: { Date(timeIntervalSince1970: 1_700_000_000) }
    )

    await coordinator.refresh()

    #expect(coordinator.states["antigravity"] == .ok(antigravityUsage))
    if case .failed(let message, let lastGood) = coordinator.states["claude"] {
        #expect(message.contains("CLI exited 1"))
        #expect(lastGood == nil)
    } else {
        Issue.record("expected claude state to be .failed, got \(String(describing: coordinator.states["claude"]))")
    }
}

@MainActor
@Test func failedProviderCarriesLastGoodFromCache() async throws {
    let dir = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    let cachedClaude = makeUsage(
        providerID: "claude",
        buckets: [Bucket(id: "session", label: "Session", remainingFraction: 0.55, resetsAt: nil)],
        fetchedAt: Date(timeIntervalSince1970: 1_699_999_000)
    )
    let cache = UsageCache(directory: dir)
    try cache.save(["claude": cachedClaude])

    let coordinator = UsageCoordinator(
        adapters: [
            StubAdapter(providerID: "claude", displayName: "Claude Code") {
                throw AdapterError.binaryUnavailable("claude not found")
            },
        ],
        cache: cache,
        sampleLog: SampleLog(directory: dir),
        notifier: ThresholdNotifier(directory: dir),
        deliver: { Set($0.map(\.key)) },
        now: { Date(timeIntervalSince1970: 1_700_000_000) }
    )

    await coordinator.refresh()

    if case .failed(let message, let lastGood) = coordinator.states["claude"] {
        #expect(message.contains("claude not found"))
        #expect(lastGood == cachedClaude)
    } else {
        Issue.record("expected claude state to be .failed with cached lastGood")
    }
}

@MainActor
@Test func failedProviderFiresNoNotifications() async throws {
    let dir = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    let now = Date(timeIntervalSince1970: 1_700_000_000)
    let futureReset = now.addingTimeInterval(3600)

    // Pre-seed cache with a critical bucket for claude so any accidental evaluation
    // against last-good cached data would trigger a notification.
    let cachedCriticalClaude = makeUsage(
        providerID: "claude",
        buckets: [Bucket(id: "session", label: "Session", remainingFraction: 0.05, resetsAt: futureReset)],
        fetchedAt: now.addingTimeInterval(-300)
    )
    let cache = UsageCache(directory: dir)
    try cache.save(["claude": cachedCriticalClaude])

    let notifier = ThresholdNotifier(directory: dir)
    let delivered = LockedBox<[PendingNotification]>([])

    let coordinator = UsageCoordinator(
        adapters: [
            StubAdapter(providerID: "claude", displayName: "Claude Code") {
                throw AdapterError.commandFailed("offline")
            },
            StubAdapter(providerID: "antigravity", displayName: "Antigravity") {
                makeUsage(
                    providerID: "antigravity",
                    buckets: [Bucket(id: "5h", label: "5 hours", remainingFraction: 0.80, resetsAt: futureReset)],
                    fetchedAt: now
                )
            },
        ],
        cache: cache,
        sampleLog: SampleLog(directory: dir),
        notifier: notifier,
        deliver: { notifications in
            delivered.mutate { $0.append(contentsOf: notifications) }
            return Set(notifications.map(\.key))
        },
        now: { now }
    )

    await coordinator.refresh()

    #expect(delivered.get().isEmpty)
    #expect(notifier.loadFired().isEmpty)
}

@MainActor
@Test func adaptersRunConcurrentlyNotSequentially() async throws {
    let dir = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    let now = Date(timeIntervalSince1970: 1_700_000_000)
    let claudeUsage = makeUsage(
        providerID: "claude",
        buckets: [Bucket(id: "session", label: "Session", remainingFraction: 0.6, resetsAt: nil)],
        fetchedAt: now
    )
    let agyUsage = makeUsage(
        providerID: "antigravity",
        buckets: [Bucket(id: "5h", label: "5 hours", remainingFraction: 0.7, resetsAt: nil)],
        fetchedAt: now
    )

    let coordinator = UsageCoordinator(
        adapters: [
            StubAdapter(providerID: "claude", delay: .milliseconds(200)) { claudeUsage },
            StubAdapter(providerID: "antigravity", delay: .milliseconds(200)) { agyUsage },
        ],
        cache: UsageCache(directory: dir),
        sampleLog: SampleLog(directory: dir),
        notifier: ThresholdNotifier(directory: dir),
        deliver: { Set($0.map(\.key)) },
        now: { now }
    )

    let clock = ContinuousClock()
    let elapsed = await clock.measure {
        await coordinator.refresh()
    }

    #expect(coordinator.states["claude"] == .ok(claudeUsage))
    #expect(coordinator.states["antigravity"] == .ok(agyUsage))
    #expect(elapsed < .milliseconds(350))
}

@MainActor
@Test func successfulRefreshAppendsSamplesAndPersistsCache() async throws {
    let dir = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    let now = Date(timeIntervalSince1970: 1_700_000_000)
    let cache = UsageCache(directory: dir)
    let sampleLog = SampleLog(directory: dir)

    // Pre-existing cached entry for another provider must survive the merge.
    let preexisting = makeUsage(
        providerID: "legacy",
        buckets: [Bucket(id: "day", label: "Day", remainingFraction: 0.9, resetsAt: nil)],
        fetchedAt: now.addingTimeInterval(-600)
    )
    try cache.save(["legacy": preexisting])

    let claudeUsage = ProviderUsage(
        providerID: "claude",
        groups: [
            BucketGroup(
                name: nil,
                buckets: [
                    Bucket(id: "session", label: "Session", remainingFraction: 0.42, resetsAt: now.addingTimeInterval(3600)),
                    Bucket(id: "week", label: "This week", remainingFraction: 0.81, resetsAt: now.addingTimeInterval(86400)),
                ]
            ),
        ],
        fetchedAt: now
    )
    let agyUsage = makeUsage(
        providerID: "antigravity",
        buckets: [Bucket(id: "5h", label: "5 hours", remainingFraction: 0.63, resetsAt: nil)],
        fetchedAt: now
    )

    let coordinator = UsageCoordinator(
        adapters: [
            StubAdapter(providerID: "claude", displayName: "Claude Code") { claudeUsage },
            StubAdapter(providerID: "antigravity", displayName: "Antigravity") { agyUsage },
        ],
        cache: cache,
        sampleLog: sampleLog,
        notifier: ThresholdNotifier(directory: dir),
        deliver: { Set($0.map(\.key)) },
        now: { now }
    )

    await coordinator.refresh()

    #expect(coordinator.lastRefresh == now)

    let persistedCache = cache.load()
    #expect(persistedCache["claude"] == claudeUsage)
    #expect(persistedCache["antigravity"] == agyUsage)
    #expect(persistedCache["legacy"] == preexisting)

    let samples = sampleLog.load()
    #expect(samples.count == 3)
    #expect(samples.contains(Sample(timestamp: now, providerID: "claude", bucketID: "session", remainingFraction: 0.42)))
    #expect(samples.contains(Sample(timestamp: now, providerID: "claude", bucketID: "week", remainingFraction: 0.81)))
    #expect(samples.contains(Sample(timestamp: now, providerID: "antigravity", bucketID: "5h", remainingFraction: 0.63)))
}

@MainActor
@Test func failedProviderPreservesPreviouslyCachedUsageOnPartialSuccess() async throws {
    let dir = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    let now = Date(timeIntervalSince1970: 1_700_000_000)
    let cachedClaude = makeUsage(
        providerID: "claude",
        buckets: [Bucket(id: "session", label: "Session", remainingFraction: 0.5, resetsAt: nil)],
        fetchedAt: now.addingTimeInterval(-600)
    )
    let agyUsage = makeUsage(
        providerID: "antigravity",
        buckets: [Bucket(id: "5h", label: "5 hours", remainingFraction: 0.8, resetsAt: nil)],
        fetchedAt: now
    )

    let cache = UsageCache(directory: dir)
    try cache.save(["claude": cachedClaude])

    let coordinator = UsageCoordinator(
        adapters: [
            StubAdapter(providerID: "claude") { throw AdapterError.commandFailed("timeout") },
            StubAdapter(providerID: "antigravity") { agyUsage },
        ],
        cache: cache,
        sampleLog: SampleLog(directory: dir),
        notifier: ThresholdNotifier(directory: dir),
        deliver: { Set($0.map(\.key)) },
        now: { now }
    )

    await coordinator.refresh()

    let persistedCache = cache.load()
    #expect(persistedCache["claude"] == cachedClaude)
    #expect(persistedCache["antigravity"] == agyUsage)
}

@MainActor
@Test func deliversAndRecordsNotificationsForOkProvidersOnly() async throws {
    let dir = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    let now = Date(timeIntervalSince1970: 1_700_000_000)
    let resetAt = now.addingTimeInterval(3600)
    let cache = UsageCache(directory: dir)
    try cache.save([
        "antigravity": makeUsage(
            providerID: "antigravity",
            buckets: [Bucket(id: "5h", label: "5 hours", remainingFraction: 0.04, resetsAt: resetAt)],
            fetchedAt: now.addingTimeInterval(-300)
        ),
    ])

    let notifier = ThresholdNotifier(directory: dir)
    let delivered = LockedBox<[PendingNotification]>([])

    let coordinator = UsageCoordinator(
        adapters: [
            StubAdapter(providerID: "claude", displayName: "Claude Code") {
                makeUsage(
                    providerID: "claude",
                    buckets: [Bucket(id: "session", label: "Session", remainingFraction: 0.08, resetsAt: resetAt)],
                    fetchedAt: now
                )
            },
            StubAdapter(providerID: "antigravity", displayName: "Antigravity") {
                throw AdapterError.commandFailed("down")
            },
        ],
        cache: cache,
        sampleLog: SampleLog(directory: dir),
        notifier: notifier,
        deliver: { notifications in
            delivered.mutate { $0.append(contentsOf: notifications) }
            return Set(notifications.map(\.key))
        },
        now: { now }
    )

    await coordinator.refresh()

    let firstBatch = delivered.get()
    #expect(firstBatch.count == 1)
    #expect(firstBatch.first?.key.providerID == "claude")
    #expect(firstBatch.first?.key.threshold == Severity.criticalThreshold)
    #expect(firstBatch.first?.title == "Claude Code Session")
    #expect(notifier.loadFired().count == 1)

    // Refreshing again in the same reset window must not re-fire.
    await coordinator.refresh()
    #expect(delivered.get().count == 1)
}

@MainActor
@Test func refreshIfStaleSkipsWhenDataIsFresh() async throws {
    let dir = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    let start = Date(timeIntervalSince1970: 1_700_000_000)
    let clock = LockedBox<Date>(start)
    let fetchCount = LockedBox<Int>(0)

    let coordinator = UsageCoordinator(
        adapters: [
            StubAdapter(providerID: "claude") {
                fetchCount.mutate { $0 += 1 }
                return makeUsage(
                    providerID: "claude",
                    buckets: [Bucket(id: "session", label: "Session", remainingFraction: 0.7, resetsAt: nil)],
                    fetchedAt: clock.get()
                )
            },
        ],
        cache: UsageCache(directory: dir),
        sampleLog: SampleLog(directory: dir),
        notifier: ThresholdNotifier(directory: dir),
        deliver: { Set($0.map(\.key)) },
        now: { clock.get() }
    )

    await coordinator.refresh()
    #expect(fetchCount.get() == 1)
    #expect(coordinator.lastRefresh == start)

    clock.set(start.addingTimeInterval(30))
    await coordinator.refreshIfStale(olderThan: 60)

    #expect(fetchCount.get() == 1)
    #expect(coordinator.lastRefresh == start)
}

@MainActor
@Test func refreshIfStaleRefreshesWhenDataIsOld() async throws {
    let dir = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    let start = Date(timeIntervalSince1970: 1_700_000_000)
    let clock = LockedBox<Date>(start)
    let fetchCount = LockedBox<Int>(0)

    let coordinator = UsageCoordinator(
        adapters: [
            StubAdapter(providerID: "claude") {
                fetchCount.mutate { $0 += 1 }
                return makeUsage(
                    providerID: "claude",
                    buckets: [Bucket(id: "session", label: "Session", remainingFraction: 0.7, resetsAt: nil)],
                    fetchedAt: clock.get()
                )
            },
        ],
        cache: UsageCache(directory: dir),
        sampleLog: SampleLog(directory: dir),
        notifier: ThresholdNotifier(directory: dir),
        deliver: { Set($0.map(\.key)) },
        now: { clock.get() }
    )

    // Never refreshed yet -> should refresh immediately.
    await coordinator.refreshIfStale(olderThan: 60)
    #expect(fetchCount.get() == 1)
    #expect(coordinator.lastRefresh == start)

    let later = start.addingTimeInterval(61)
    clock.set(later)
    await coordinator.refreshIfStale(olderThan: 60)

    #expect(fetchCount.get() == 2)
    #expect(coordinator.lastRefresh == later)
}

@MainActor
@Test func overlappingRefreshesCoalesceIntoSingleFetchCycle() async throws {
    let dir = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    let now = Date(timeIntervalSince1970: 1_700_000_000)
    let resetAt = now.addingTimeInterval(3600)
    let claudeFetches = LockedBox<Int>(0)
    let agyFetches = LockedBox<Int>(0)
    let delivered = LockedBox<[PendingNotification]>([])

    let claudeUsage = makeUsage(
        providerID: "claude",
        buckets: [Bucket(id: "session", label: "Session", remainingFraction: 0.05, resetsAt: resetAt)],
        fetchedAt: now
    )
    let agyUsage = makeUsage(
        providerID: "antigravity",
        buckets: [Bucket(id: "5h", label: "5 hours", remainingFraction: 0.7, resetsAt: nil)],
        fetchedAt: now
    )

    let coordinator = UsageCoordinator(
        adapters: [
            StubAdapter(providerID: "claude", displayName: "Claude Code", delay: .milliseconds(200)) {
                claudeFetches.mutate { $0 += 1 }
                return claudeUsage
            },
            StubAdapter(providerID: "antigravity", displayName: "Antigravity", delay: .milliseconds(200)) {
                agyFetches.mutate { $0 += 1 }
                return agyUsage
            },
        ],
        cache: UsageCache(directory: dir),
        sampleLog: SampleLog(directory: dir),
        notifier: ThresholdNotifier(directory: dir),
        deliver: { notifications in
            try? await Task.sleep(for: .milliseconds(50))
            delivered.mutate { $0.append(contentsOf: notifications) }
            return Set(notifications.map(\.key))
        },
        now: { now }
    )

    async let first: Void = coordinator.refresh()
    async let second: Void = coordinator.refresh()
    async let third: Void = coordinator.refreshIfStale(olderThan: 60)
    _ = await (first, second, third)

    #expect(claudeFetches.get() == 1)
    #expect(agyFetches.get() == 1)
    #expect(coordinator.states["claude"] == .ok(claudeUsage))
    #expect(coordinator.states["antigravity"] == .ok(agyUsage))
    #expect(delivered.get().count == 1)

    // After the in-flight refresh completes and clears, a subsequent refresh runs normally.
    await coordinator.refresh()
    #expect(claudeFetches.get() == 2)
    #expect(agyFetches.get() == 2)
    #expect(delivered.get().count == 1)
}

@MainActor
@Test func recordsOnlyDeliveredNotificationKeysAndRetriesUndelivered() async throws {
    let dir = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    let now = Date(timeIntervalSince1970: 1_700_000_000)
    let resetAt = now.addingTimeInterval(3600)
    let notifier = ThresholdNotifier(directory: dir)
    let attempt = LockedBox<Int>(0)
    let deliveredBatches = LockedBox<[[String]]>([])

    let coordinator = UsageCoordinator(
        adapters: [
            StubAdapter(providerID: "claude", displayName: "Claude Code") {
                makeUsage(
                    providerID: "claude",
                    buckets: [Bucket(id: "session", label: "Session", remainingFraction: 0.08, resetsAt: resetAt)],
                    fetchedAt: now
                )
            },
            StubAdapter(providerID: "antigravity", displayName: "Antigravity") {
                makeUsage(
                    providerID: "antigravity",
                    buckets: [Bucket(id: "5h", label: "5 hours", remainingFraction: 0.05, resetsAt: resetAt)],
                    fetchedAt: now
                )
            },
        ],
        cache: UsageCache(directory: dir),
        sampleLog: SampleLog(directory: dir),
        notifier: notifier,
        deliver: { notifications in
            let currentAttempt = attempt.get()
            attempt.set(currentAttempt + 1)

            // First attempt simulates unauthorized (.notDetermined): nothing delivered.
            if currentAttempt == 0 {
                return []
            }

            // Second attempt delivers only claude; antigravity fails to deliver.
            if currentAttempt == 1 {
                let subset = notifications.filter { $0.key.providerID == "claude" }
                deliveredBatches.mutate { $0.append(subset.map(\.key.providerID)) }
                return Set(subset.map(\.key))
            }

            // Third attempt delivers whatever remains (only antigravity should be pending).
            deliveredBatches.mutate { $0.append(notifications.map(\.key.providerID)) }
            return Set(notifications.map(\.key))
        },
        now: { now }
    )

    await coordinator.refresh()
    #expect(notifier.loadFired().isEmpty)

    await coordinator.refresh()
    #expect(notifier.loadFired().count == 1)
    #expect(notifier.loadFired().first?.providerID == "claude")

    await coordinator.refresh()
    #expect(notifier.loadFired().count == 2)
    #expect(deliveredBatches.get() == [["claude"], ["antigravity"]])
}

@MainActor
@Test func allFailedRefreshDoesNotAdvanceLastRefresh() async throws {
    let dir = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    let t0 = Date(timeIntervalSince1970: 1_700_000_000)
    let clock = LockedBox<Date>(t0)
    let shouldFail = LockedBox<Bool>(true)
    let fetchCount = LockedBox<Int>(0)

    let coordinator = UsageCoordinator(
        adapters: [
            StubAdapter(providerID: "claude") {
                fetchCount.mutate { $0 += 1 }
                if shouldFail.get() {
                    throw AdapterError.commandFailed("offline")
                }
                return makeUsage(
                    providerID: "claude",
                    buckets: [Bucket(id: "session", label: "Session", remainingFraction: 0.7, resetsAt: nil)],
                    fetchedAt: clock.get()
                )
            },
            StubAdapter(providerID: "antigravity") {
                if shouldFail.get() {
                    throw AdapterError.commandFailed("offline")
                }
                return makeUsage(
                    providerID: "antigravity",
                    buckets: [Bucket(id: "5h", label: "5 hours", remainingFraction: 0.8, resetsAt: nil)],
                    fetchedAt: clock.get()
                )
            },
        ],
        cache: UsageCache(directory: dir),
        sampleLog: SampleLog(directory: dir),
        notifier: ThresholdNotifier(directory: dir),
        deliver: { Set($0.map(\.key)) },
        now: { clock.get() }
    )

    // Initial all-failed refresh leaves lastRefresh nil so staleness retries immediately.
    await coordinator.refresh()
    #expect(coordinator.lastRefresh == nil)
    #expect(fetchCount.get() == 1)

    let t1 = t0.addingTimeInterval(10)
    clock.set(t1)
    shouldFail.set(false)
    await coordinator.refreshIfStale(olderThan: 60)
    #expect(fetchCount.get() == 2)
    #expect(coordinator.lastRefresh == t1)

    // A later all-failed refresh preserves the previous successful lastRefresh.
    let t2 = t1.addingTimeInterval(65)
    clock.set(t2)
    shouldFail.set(true)
    await coordinator.refresh()
    #expect(fetchCount.get() == 3)
    #expect(coordinator.lastRefresh == t1)

    // Because lastRefresh stayed at t1 (65s ago), refreshIfStale(olderThan: 60) retries.
    shouldFail.set(false)
    await coordinator.refreshIfStale(olderThan: 60)
    #expect(fetchCount.get() == 4)
    #expect(coordinator.lastRefresh == t2)
}

@MainActor
@Test func initSeedsOnlyEnabledStatesFromCacheAsLoadingWithLastGood() async throws {
    let dir = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    let now = Date(timeIntervalSince1970: 1_700_000_000)
    let cachedClaude = makeUsage(
        providerID: "claude",
        buckets: [Bucket(id: "session", label: "Session", remainingFraction: 0.42, resetsAt: nil)],
        fetchedAt: now.addingTimeInterval(-300)
    )
    let cache = UsageCache(directory: dir)
    try cache.save(["claude": cachedClaude, "disabled": cachedClaude])

    let coordinator = UsageCoordinator(
        adapters: [StubAdapter(providerID: "claude") { cachedClaude }],
        cache: cache,
        sampleLog: SampleLog(directory: dir),
        notifier: ThresholdNotifier(directory: dir),
        deliver: { Set($0.map(\.key)) },
        now: { now }
    )

    #expect(coordinator.lastRefresh == nil)
    #expect(coordinator.states["disabled"] == nil)
    if case .failed(let message, let lastGood) = coordinator.states["claude"] {
        #expect(message == "Loading…")
        #expect(lastGood == cachedClaude)
    } else {
        Issue.record("expected claude state seeded as .failed(loading, lastGood), got \(String(describing: coordinator.states["claude"]))")
    }
    coordinator.replaceAdapters([])
    #expect(coordinator.states.isEmpty)
}

@MainActor
@Test func coordinatorReadsLatestNotificationPreferencesOnEachRefresh() async throws {
    let dir = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    let now = Date(timeIntervalSince1970: 1_700_000_000)
    let resetAt = now.addingTimeInterval(3600)
    let prefsBox = LockedBox<NotificationPreferences>(NotificationPreferences(isEnabled: false))
    let delivered = LockedBox<[PendingNotification]>([])

    let coordinator = UsageCoordinator(
        adapters: [
            StubAdapter(providerID: "claude", displayName: "Claude Code") {
                makeUsage(
                    providerID: "claude",
                    buckets: [Bucket(id: "session", label: "Session", remainingFraction: 0.30, resetsAt: resetAt)],
                    fetchedAt: now
                )
            },
        ],
        cache: UsageCache(directory: dir),
        sampleLog: SampleLog(directory: dir),
        notifier: ThresholdNotifier(directory: dir),
        deliver: { notifications in
            delivered.mutate { $0.append(contentsOf: notifications) }
            return Set(notifications.map(\.key))
        },
        notificationPreferences: { prefsBox.get() },
        now: { now }
    )

    // Disabled -> nothing fires even when below custom threshold.
    await coordinator.refresh()
    #expect(delivered.get().isEmpty)

    // Enable with 35% warning threshold -> fires on next refresh.
    prefsBox.set(NotificationPreferences(isEnabled: true, warningThreshold: 0.35, criticalThreshold: 0.10))
    await coordinator.refresh()
    #expect(delivered.get().count == 1)
    #expect(delivered.get().first?.key.threshold == 0.35)
}
