import Foundation
import Testing
@testable import GaugeCore

@Test func statusUsesLowestLiveQuota() {
    func usage(_ id: String, _ fraction: Double) -> ProviderUsage {
        ProviderUsage(providerID: id, groups: [BucketGroup(name: nil, buckets: [
            Bucket(id: "session", label: "Session", remainingFraction: 0.84, resetsAt: nil),
            Bucket(id: "week", label: "Weekly", remainingFraction: fraction, resetsAt: nil),
        ])], fetchedAt: .now)
    }
    let states: [String: ProviderState] = [
        "b": .ok(usage("b", 0.216)),
        "a": .ok(usage("a", 1)),
        "c": .failed(message: "offline", lastGood: usage("c", 0)),
    ]
    #expect(QuotaSummary.title(for: states) == "22%")
}

@Test func missingQuotaIsDistinctFromZero() {
    #expect(QuotaSummary.title(for: [:]) == "—")
    #expect(QuotaSummary.title(for: ["a": .failed(message: "offline", lastGood: nil)]) == "—")
    let depleted = Bucket(id: "week", label: "Weekly", remainingFraction: 0, resetsAt: nil)
    let usage = ProviderUsage(providerID: "a", groups: [.init(name: nil, buckets: [depleted])], fetchedAt: .now)
    #expect(QuotaSummary.title(for: ["a": .ok(usage)]) == "0%")
}
