import Combine
import Foundation

/// Per-provider fetch state exposed by `UsageCoordinator`.
public enum ProviderState: Sendable, Equatable {
    case ok(ProviderUsage)
    case failed(message: String, lastGood: ProviderUsage?)
}

/// Orchestrates concurrent adapter fetches, disk caching, sample logging,
/// and threshold notification evaluation with per-provider failure isolation.
@MainActor
public final class UsageCoordinator: ObservableObject {
    @Published public private(set) var states: [String: ProviderState] = [:]
    @Published public private(set) var lastRefresh: Date?

    private var adapters: [UsageAdapter]
    private var generation = 0
    private let cache: UsageCache
    private let sampleLog: SampleLog
    private let notifier: ThresholdNotifier
    private let deliver: @Sendable ([PendingNotification]) async -> Set<NotificationKey>
    private let notificationPreferences: @Sendable () -> NotificationPreferences
    private let now: @Sendable () -> Date
    private var inFlightRefresh: Task<Void, Never>?

    public init(
        adapters: [UsageAdapter],
        cache: UsageCache,
        sampleLog: SampleLog,
        notifier: ThresholdNotifier,
        deliver: @escaping @Sendable ([PendingNotification]) async -> Set<NotificationKey>,
        notificationPreferences: @escaping @Sendable () -> NotificationPreferences = { .default },
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.adapters = adapters
        self.cache = cache
        self.sampleLog = sampleLog
        self.notifier = notifier
        self.deliver = deliver
        self.notificationPreferences = notificationPreferences
        self.now = now
        let active = Set(adapters.map(\.providerID))
        self.states = cache.load().filter { active.contains($0.key) }.mapValues { usage in
            .failed(message: "Loading…", lastGood: usage)
        }
    }

    /// Stop old requests and hide removed agents before starting the next refresh.
    public func replaceAdapters(_ next: [UsageAdapter]) {
        generation += 1
        inFlightRefresh?.cancel()
        inFlightRefresh = nil
        adapters = next
        let active = Set(next.map(\.providerID))
        states = states.filter { active.contains($0.key) }
        lastRefresh = nil
    }

    /// Fetches all configured adapters concurrently, updates published states,
    /// persists cache and samples, and delivers any newly crossed notifications.
    /// Overlapping callers coalesce onto the same in-flight refresh task.
    public func refresh() async {
        if let inFlightRefresh {
            await inFlightRefresh.value
            return
        }

        let current = generation
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { if self.generation == current { self.inFlightRefresh = nil } }
            guard !Task.isCancelled else { return }
            await self.performRefresh()
        }
        inFlightRefresh = task
        await task.value
    }

    private func performRefresh() async {
        let adapters = self.adapters

        let outcomes = await withTaskGroup(of: FetchOutcome.self, returning: [FetchOutcome].self) { group in
            for adapter in adapters {
                group.addTask {
                    do {
                        let usage = try await adapter.fetch()
                        return .success(providerID: adapter.providerID, usage: usage)
                    } catch {
                        return .failure(providerID: adapter.providerID, message: Self.errorMessage(for: error))
                    }
                }
            }

            var results: [FetchOutcome] = []
            results.reserveCapacity(adapters.count)
            for await outcome in group {
                results.append(outcome)
            }
            return results
        }

        if Task.isCancelled {
            return
        }

        let timestamp = now()
        let cached = cache.load()
        var mergedCache = cached
        var newStates: [String: ProviderState] = [:]
        var okUsage: [String: ProviderUsage] = [:]
        var samples: [Sample] = []

        for outcome in outcomes {
            switch outcome {
            case .success(let providerID, let usage):
                newStates[providerID] = .ok(usage)
                okUsage[providerID] = usage
                mergedCache[providerID] = usage
                for group in usage.groups {
                    for bucket in group.buckets {
                        samples.append(Sample(
                            timestamp: timestamp,
                            providerID: providerID,
                            bucketID: bucket.id,
                            remainingFraction: bucket.remainingFraction
                        ))
                    }
                }
            case .failure(let providerID, let message):
                // Failed providers keep their cached last-good for display only;
                // they are intentionally excluded from okUsage and samples so
                // they never trigger notifications or pollute history.
                newStates[providerID] = .failed(message: message, lastGood: cached[providerID])
            }
        }

        states = newStates

        if !okUsage.isEmpty {
            lastRefresh = timestamp
            try? cache.save(mergedCache)
        }
        if !samples.isEmpty {
            try? sampleLog.append(samples, now: timestamp)
        }

        let displayNames = Dictionary(
            adapters.map { ($0.providerID, $0.displayName) },
            uniquingKeysWith: { _, latest in latest }
        )
        let fired = notifier.loadFired()
        let pending = ThresholdNotifier.evaluate(
            usage: okUsage,
            displayNames: displayNames,
            fired: fired,
            now: timestamp,
            preferences: notificationPreferences()
        )
        if !pending.isEmpty {
            let deliveredKeys = await deliver(pending)
            let recordedKeys = pending.map(\.key).filter { deliveredKeys.contains($0) }
            if !recordedKeys.isEmpty {
                try? notifier.recordFired(recordedKeys, now: timestamp)
            }
        }
    }

    /// Triggers `refresh()` only if no refresh has completed yet or the last
    /// refresh is at least `olderThan` seconds ago.
    public func refreshIfStale(olderThan: TimeInterval) async {
        if let lastRefresh, now().timeIntervalSince(lastRefresh) < olderThan {
            return
        }
        await refresh()
    }

    private enum FetchOutcome: Sendable {
        case success(providerID: String, usage: ProviderUsage)
        case failure(providerID: String, message: String)
    }

    private nonisolated static func errorMessage(for error: any Error) -> String {
        if let adapterError = error as? AdapterError {
            switch adapterError {
            case .parseFailed(let detail),
                 .binaryUnavailable(let detail),
                 .commandFailed(let detail):
                return detail
            }
        }
        return error.localizedDescription
    }
}
