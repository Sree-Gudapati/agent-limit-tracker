import GaugeCore
import SwiftUI

enum ProviderDisplay {
    static func displayName(for providerID: String) -> String {
        switch providerID {
        case "claude":
            "Claude Code"
        case "antigravity":
            "Antigravity"
        default:
            providerID.capitalized
        }
    }
}

enum RelativeAgeFormatter {
    /// Formats a past elapsed interval such as `"just now"`, `"22m ago"`, `"2h ago"`, or `"3d ago"`.
    static func ago(from date: Date, now: Date) -> String {
        let elapsed = max(0, now.timeIntervalSince(date))
        let totalMinutes = Int(elapsed / 60)

        if totalMinutes < 1 {
            return "just now"
        }
        if totalMinutes < 60 {
            return "\(totalMinutes)m ago"
        }
        let hours = totalMinutes / 60
        if hours < 24 {
            return "\(hours)h ago"
        }
        let days = hours / 24
        return "\(days)d ago"
    }
}

/// Renders one provider's header (panel-sized ring + display name) and either its
/// grouped quota buckets or an explicit error state with clearly stale cached figures.
struct ProviderSection: View {
    let providerID: String
    let state: ProviderState
    var now: Date = .now

    private var ringFraction: Double {
        switch state {
        case .ok(let usage):
            usage.tightestBucket?.remainingFraction ?? 0
        case .failed:
            0
        }
    }

    private var isFailed: Bool {
        if case .failed = state {
            return true
        }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                RingView(
                    fraction: ringFraction,
                    provider: providerID,
                    lineWidth: 2.5,
                    isFailed: isFailed,
                    holeColor: Theme.panelRingHole
                )
                .frame(width: 16, height: 16)

                Text(ProviderDisplay.displayName(for: providerID))
                    .font(.subheadline.weight(.semibold))

                Spacer()
            }

            switch state {
            case .ok(let usage):
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(usage.groups.enumerated()), id: \.offset) { _, group in
                        VStack(alignment: .leading, spacing: 8) {
                            if let name = group.name {
                                Text(name)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                            }

                            ForEach(group.buckets) { bucket in
                                BucketRow(bucket: bucket, provider: providerID, now: now)
                            }
                        }
                    }
                }

            case .failed(let message, let lastGood):
                VStack(alignment: .leading, spacing: 4) {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if let lastGood {
                        Text(staleSummary(for: lastGood))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
    }

    private func staleSummary(for usage: ProviderUsage) -> String {
        let age = RelativeAgeFormatter.ago(from: usage.fetchedAt, now: now)
        let percentages = usage.groups
            .flatMap(\.buckets)
            .map { "\($0.remainingPercent)%" }

        if percentages.isEmpty {
            return "last good \(age)"
        }
        return "last good \(age) · \(percentages.joined(separator: " / "))"
    }
}

#Preview("ProviderSection · Normal · Light") {
    let now = Date()
    VStack(alignment: .leading, spacing: 16) {
        ProviderSection(
            providerID: "claude",
            state: .ok(ProviderUsage(
                providerID: "claude",
                groups: [
                    BucketGroup(name: nil, buckets: [
                        Bucket(id: "session", label: "Session", remainingFraction: 0.57, resetsAt: now.addingTimeInterval(2 * 3600 + 20 * 60)),
                        Bucket(id: "week", label: "This week", remainingFraction: 0.86, resetsAt: now.addingTimeInterval(6 * 86400)),
                    ])
                ],
                fetchedAt: now
            )),
            now: now
        )
        Divider()
        ProviderSection(
            providerID: "antigravity",
            state: .ok(ProviderUsage(
                providerID: "antigravity",
                groups: [
                    BucketGroup(name: "Gemini Models", buckets: [
                        Bucket(id: "5h", label: "5 hours", remainingFraction: 0.60, resetsAt: now.addingTimeInterval(3 * 3600)),
                        Bucket(id: "weekly", label: "This week", remainingFraction: 0.90, resetsAt: now.addingTimeInterval(5 * 86400)),
                    ])
                ],
                fetchedAt: now
            )),
            now: now
        )
    }
    .frame(width: 276)
    .padding()
    .preferredColorScheme(.light)
}

#Preview("ProviderSection · Normal · Dark") {
    let now = Date()
    VStack(alignment: .leading, spacing: 16) {
        ProviderSection(
            providerID: "claude",
            state: .ok(ProviderUsage(
                providerID: "claude",
                groups: [
                    BucketGroup(name: nil, buckets: [
                        Bucket(id: "session", label: "Session", remainingFraction: 0.57, resetsAt: now.addingTimeInterval(2 * 3600 + 20 * 60)),
                        Bucket(id: "week", label: "This week", remainingFraction: 0.86, resetsAt: now.addingTimeInterval(6 * 86400)),
                    ])
                ],
                fetchedAt: now
            )),
            now: now
        )
        Divider()
        ProviderSection(
            providerID: "antigravity",
            state: .ok(ProviderUsage(
                providerID: "antigravity",
                groups: [
                    BucketGroup(name: "Gemini Models", buckets: [
                        Bucket(id: "5h", label: "5 hours", remainingFraction: 0.60, resetsAt: now.addingTimeInterval(3 * 3600)),
                        Bucket(id: "weekly", label: "This week", remainingFraction: 0.90, resetsAt: now.addingTimeInterval(5 * 86400)),
                    ])
                ],
                fetchedAt: now
            )),
            now: now
        )
    }
    .frame(width: 276)
    .padding()
    .preferredColorScheme(.dark)
}

#Preview("ProviderSection · Low · Light") {
    let now = Date()
    VStack(alignment: .leading, spacing: 16) {
        ProviderSection(
            providerID: "claude",
            state: .ok(ProviderUsage(
                providerID: "claude",
                groups: [
                    BucketGroup(name: nil, buckets: [
                        Bucket(id: "session", label: "Session", remainingFraction: 0.22, resetsAt: now.addingTimeInterval(90 * 60)),
                        Bucket(id: "week", label: "This week", remainingFraction: 0.09, resetsAt: now.addingTimeInterval(2 * 86400)),
                    ])
                ],
                fetchedAt: now
            )),
            now: now
        )
    }
    .frame(width: 276)
    .padding()
    .preferredColorScheme(.light)
}

#Preview("ProviderSection · Low · Dark") {
    let now = Date()
    VStack(alignment: .leading, spacing: 16) {
        ProviderSection(
            providerID: "claude",
            state: .ok(ProviderUsage(
                providerID: "claude",
                groups: [
                    BucketGroup(name: nil, buckets: [
                        Bucket(id: "session", label: "Session", remainingFraction: 0.22, resetsAt: now.addingTimeInterval(90 * 60)),
                        Bucket(id: "week", label: "This week", remainingFraction: 0.09, resetsAt: now.addingTimeInterval(2 * 86400)),
                    ])
                ],
                fetchedAt: now
            )),
            now: now
        )
    }
    .frame(width: 276)
    .padding()
    .preferredColorScheme(.dark)
}

#Preview("ProviderSection · Failed · Light") {
    let now = Date()
    VStack(alignment: .leading, spacing: 16) {
        ProviderSection(
            providerID: "antigravity",
            state: .failed(
                message: "agy exited with status 1",
                lastGood: ProviderUsage(
                    providerID: "antigravity",
                    groups: [
                        BucketGroup(name: "Gemini Models", buckets: [
                            Bucket(id: "5h", label: "5 hours", remainingFraction: 0.60, resetsAt: now.addingTimeInterval(3 * 3600)),
                            Bucket(id: "weekly", label: "This week", remainingFraction: 0.90, resetsAt: now.addingTimeInterval(5 * 86400)),
                        ])
                    ],
                    fetchedAt: now.addingTimeInterval(-22 * 60)
                )
            ),
            now: now
        )
        Divider()
        ProviderSection(
            providerID: "claude",
            state: .failed(message: "claude binary not found", lastGood: nil),
            now: now
        )
    }
    .frame(width: 276)
    .padding()
    .preferredColorScheme(.light)
}

#Preview("ProviderSection · Failed · Dark") {
    let now = Date()
    VStack(alignment: .leading, spacing: 16) {
        ProviderSection(
            providerID: "antigravity",
            state: .failed(
                message: "agy exited with status 1",
                lastGood: ProviderUsage(
                    providerID: "antigravity",
                    groups: [
                        BucketGroup(name: "Gemini Models", buckets: [
                            Bucket(id: "5h", label: "5 hours", remainingFraction: 0.60, resetsAt: now.addingTimeInterval(3 * 3600)),
                            Bucket(id: "weekly", label: "This week", remainingFraction: 0.90, resetsAt: now.addingTimeInterval(5 * 86400)),
                        ])
                    ],
                    fetchedAt: now.addingTimeInterval(-22 * 60)
                )
            ),
            now: now
        )
        Divider()
        ProviderSection(
            providerID: "claude",
            state: .failed(message: "claude binary not found", lastGood: nil),
            now: now
        )
    }
    .frame(width: 276)
    .padding()
    .preferredColorScheme(.dark)
}
