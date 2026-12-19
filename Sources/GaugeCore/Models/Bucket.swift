import Foundation

/// Severity classification derived from a bucket's remaining fraction.
public enum Severity: Sendable, Equatable {
    case normal
    case warning
    case critical

    /// Fraction at or below which a bucket enters the warning band.
    public static let warningThreshold = 0.25
    /// Fraction below which a bucket enters the critical band.
    public static let criticalThreshold = 0.10
}

/// A single quota bucket (e.g. "session", "week") for a provider.
public struct Bucket: Sendable, Identifiable, Codable, Equatable {
    public let id: String          // "session" | "week" | "5h" | "weekly"
    public let label: String       // "Session" | "This week" | "5 hours"
    public let remainingFraction: Double   // clamped 0...1
    public let resetsAt: Date?

    public init(id: String, label: String, remainingFraction: Double, resetsAt: Date?) {
        self.id = id
        self.label = label
        self.remainingFraction = remainingFraction.clamped(to: 0.0...1.0)
        self.resetsAt = resetsAt
    }

    public var severity: Severity {
        if remainingFraction > Severity.warningThreshold {
            return .normal
        } else if remainingFraction >= Severity.criticalThreshold {
            return .warning
        } else {
            return .critical
        }
    }
}

/// A named (or unnamed) group of buckets belonging to a provider.
public struct BucketGroup: Sendable, Codable, Equatable {
    public let name: String?       // nil when provider has no grouping
    public let buckets: [Bucket]

    public init(name: String?, buckets: [Bucket]) {
        self.name = name
        self.buckets = buckets
    }
}

/// Usage snapshot for a single provider, grouped into one or more bucket groups.
public struct ProviderUsage: Sendable, Codable, Equatable {
    public let providerID: String  // "claude" | "antigravity"
    public let groups: [BucketGroup]
    public let fetchedAt: Date

    public init(providerID: String, groups: [BucketGroup], fetchedAt: Date) {
        self.providerID = providerID
        self.groups = groups
        self.fetchedAt = fetchedAt
    }

    /// The bucket with the lowest remaining fraction across all groups, or nil if there are none.
    public var tightestBucket: Bucket? {
        groups.flatMap(\.buckets).min { $0.remainingFraction < $1.remainingFraction }
    }
}

private extension Double {
    func clamped(to range: ClosedRange<Double>) -> Double {
        Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}
