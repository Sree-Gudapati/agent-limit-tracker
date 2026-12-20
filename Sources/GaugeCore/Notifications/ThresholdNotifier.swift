import Foundation

/// Identifies a single threshold crossing for one provider/bucket/reset-window.
///
/// Including `resetsAt` is what makes a fired key self-expiring: when a quota window
/// rolls over, the provider reports a new `resetsAt`, the key changes, and the
/// threshold becomes eligible to fire again with no timers or expiry bookkeeping.
public struct NotificationKey: Hashable, Codable, Sendable {
    public let providerID: String
    public let bucketID: String
    public let resetsAt: Date?
    public let threshold: Double

    public init(providerID: String, bucketID: String, resetsAt: Date?, threshold: Double) {
        self.providerID = providerID
        self.bucketID = bucketID
        self.resetsAt = resetsAt
        self.threshold = threshold
    }
}

/// A notification ready to be delivered. Delivery itself is a later task's job.
public struct PendingNotification: Sendable, Equatable {
    public let key: NotificationKey
    public let title: String
    public let body: String

    public init(key: NotificationKey, title: String, body: String) {
        self.key = key
        self.title = title
        self.body = body
    }
}

/// User-configurable settings controlling when and which threshold notifications fire.
public struct NotificationPreferences: Sendable, Codable, Equatable {
    public static let defaultWarningThreshold = Severity.warningThreshold
    public static let defaultCriticalThreshold = Severity.criticalThreshold
    public static let minimumThreshold = 0.01
    public static let maximumThreshold = 0.99

    public var isEnabled: Bool
    public var warningEnabled: Bool
    public var criticalEnabled: Bool
    public var warningThreshold: Double
    public var criticalThreshold: Double

    public static let `default` = NotificationPreferences()

    public init(
        isEnabled: Bool = true,
        warningEnabled: Bool = true,
        criticalEnabled: Bool = true,
        warningThreshold: Double = Self.defaultWarningThreshold,
        criticalThreshold: Double = Self.defaultCriticalThreshold
    ) {
        self.isEnabled = isEnabled
        self.warningEnabled = warningEnabled
        self.criticalEnabled = criticalEnabled

        let clampedWarning = min(max(warningThreshold, 0.02), Self.maximumThreshold)
        let clampedCritical = min(max(criticalThreshold, Self.minimumThreshold), clampedWarning - 0.01)
        self.warningThreshold = clampedWarning
        self.criticalThreshold = clampedCritical
    }
}

/// Decides when a bucket's remaining fraction has crossed a severity threshold and
/// persists which crossings have already been notified, so each one fires exactly
/// once per reset window.
public struct ThresholdNotifier: Sendable {
    private static let fileName = "fired-notifications.json"

    private let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    /// Pure: returns what should fire given current usage and already-fired keys.
    ///
    /// Walks every bucket of every group of every provider present in `usage`. A
    /// provider that failed to fetch is simply absent from the dictionary and
    /// contributes no notifications. When a bucket's fraction has dropped past both
    /// thresholds since the last check, only the more severe one fires.
    public static func evaluate(
        usage: [String: ProviderUsage],
        displayNames: [String: String],
        fired: Set<NotificationKey>,
        now: Date,
        preferences: NotificationPreferences = .default
    ) -> [PendingNotification] {
        guard preferences.isEnabled else { return [] }

        var pending: [PendingNotification] = []

        for (providerID, providerUsage) in usage {
            let displayName = displayNames[providerID] ?? providerID
            for group in providerUsage.groups {
                for bucket in group.buckets {
                    guard let threshold = threshold(crossedBy: bucket, preferences: preferences) else { continue }

                    let key = NotificationKey(
                        providerID: providerID,
                        bucketID: bucket.id,
                        resetsAt: bucket.resetsAt,
                        threshold: threshold
                    )
                    guard !fired.contains(key) else { continue }

                    pending.append(PendingNotification(
                        key: key,
                        title: "\(displayName) \(bucket.label)",
                        body: body(for: bucket, now: now)
                    ))
                }
            }
        }

        return pending
    }

    /// The single most-severe enabled threshold that `bucket`'s remaining fraction
    /// has crossed, or `nil` if no enabled threshold applies.
    private static func threshold(
        crossedBy bucket: Bucket,
        preferences: NotificationPreferences
    ) -> Double? {
        if preferences.criticalEnabled, bucket.remainingFraction < preferences.criticalThreshold {
            return preferences.criticalThreshold
        }
        if preferences.warningEnabled, bucket.remainingFraction <= preferences.warningThreshold {
            return preferences.warningThreshold
        }
        return nil
    }

    private static func body(for bucket: Bucket, now: Date) -> String {
        let percent = Int((bucket.remainingFraction * 100).rounded())
        var text = "\(percent)% left"
        if let relative = ResetFormatter.relative(bucket.resetsAt, now: now) {
            text += " — resets \(relative)"
        }
        return text
    }

    /// Loads the set of previously-fired keys. Never throws — a missing or corrupt
    /// file simply yields an empty set, since "nothing has fired yet" is always a
    /// safe fallback.
    public func loadFired() -> Set<NotificationKey> {
        let url = directory.appendingPathComponent(Self.fileName)
        guard let data = try? Data(contentsOf: url) else { return [] }
        guard let decoded = try? JSONDecoder().decode(Set<NotificationKey>.self, from: data) else { return [] }
        return decoded
    }

    /// Merges `keys` into the persisted fired set, then prunes any entry (old or new)
    /// whose `resetsAt` already precedes `now` — once a window has closed there is no
    /// value in remembering it, and pruning keeps the file from growing forever.
    public func recordFired(_ keys: [NotificationKey], now: Date) throws {
        var current = loadFired()
        current.formUnion(keys)
        current = current.filter { key in
            guard let resetsAt = key.resetsAt else { return true }
            return resetsAt >= now
        }

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(current)
        let url = directory.appendingPathComponent(Self.fileName)
        try data.write(to: url, options: .atomic)
    }
}
