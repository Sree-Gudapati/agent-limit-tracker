import Testing
@testable import GaugeCore
import Foundation

private func bucket(_ fraction: Double) -> Bucket {
    Bucket(id: "a", label: "A", remainingFraction: fraction, resetsAt: nil)
}

private func makeUsage() -> ProviderUsage {
    let groupOne = BucketGroup(
        name: "Group One",
        buckets: [
            Bucket(id: "session", label: "Session", remainingFraction: 0.8, resetsAt: nil),
            Bucket(id: "5h", label: "5 hours", remainingFraction: 0.5, resetsAt: nil),
        ]
    )
    let groupTwo = BucketGroup(
        name: "Group Two",
        buckets: [
            Bucket(id: "week", label: "This week", remainingFraction: 0.3, resetsAt: nil),
            Bucket(id: "weekly", label: "Weekly", remainingFraction: 0.1, resetsAt: nil),
        ]
    )
    return ProviderUsage(providerID: "x", groups: [groupOne, groupTwo], fetchedAt: .now)
}

@Test func initClampsFractionAboveOne() {
    #expect(Bucket(id: "a", label: "A", remainingFraction: 1.4, resetsAt: nil).remainingFraction == 1.0)
}

@Test func initClampsNegativeFraction() {
    #expect(Bucket(id: "a", label: "A", remainingFraction: -0.2, resetsAt: nil).remainingFraction == 0.0)
}

@Test func severityThresholds() {
    #expect(bucket(0.26).severity == .normal)
    #expect(bucket(0.25).severity == .warning)   // upper boundary inclusive
    #expect(bucket(0.10).severity == .warning)   // lower boundary inclusive
    #expect(bucket(0.09).severity == .critical)
    #expect(bucket(1.00).severity == .normal)
    #expect(bucket(0.00).severity == .critical)
}

@Test func tightestBucketIsLowestAcrossAllGroups() {
    let usage = makeUsage()
    // two groups; lowest fraction lives in the second group
    #expect(usage.tightestBucket?.id == "weekly")
}

@Test func tightestBucketIsNilWhenNoBuckets() {
    #expect(ProviderUsage(providerID: "x", groups: [], fetchedAt: .now).tightestBucket == nil)
}

@Test func decodingClampsOutOfRangeFraction() throws {
    let json = #"{"id":"a","label":"A","remainingFraction":1.9}"#.data(using: .utf8)!
    #expect(try JSONDecoder().decode(Bucket.self, from: json).remainingFraction == 1.0)
}

@Test func decodingClampsNegativeFraction() throws {
    let json = #"{"id":"a","label":"A","remainingFraction":-3.0}"#.data(using: .utf8)!
    #expect(try JSONDecoder().decode(Bucket.self, from: json).remainingFraction == 0.0)
}

@Test func providerUsageRoundTripsThroughJSON() throws {
    let resetDate = Date(timeIntervalSince1970: 1_700_000_000)
    let original = ProviderUsage(
        providerID: "claude",
        groups: [
            BucketGroup(
                name: "Group One",
                buckets: [
                    Bucket(id: "session", label: "Session", remainingFraction: 0.42, resetsAt: resetDate),
                ]
            ),
        ],
        fetchedAt: Date(timeIntervalSince1970: 1_700_000_100)
    )

    let data = try JSONEncoder().encode(original)
    let decoded = try JSONDecoder().decode(ProviderUsage.self, from: data)

    #expect(decoded == original)
}
