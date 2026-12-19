import GaugeCore
import SwiftUI

/// Compact macOS menu bar item label showing one ~13pt ring and the tightest remaining
/// percentage per provider, separated by `·` (e.g. `◐ 57 · ◔ 60`).
/// Failed providers (or providers without buckets) render a grey ring and `—`.
struct MenuBarLabel: View {
    let states: [String: ProviderState]

    private var sortedProviders: [(id: String, state: ProviderState)] {
        states.keys.sorted().compactMap { key in
            guard let state = states[key] else { return nil }
            return (id: key, state: state)
        }
    }

    var body: some View {
        HStack(spacing: 5) {
            if sortedProviders.isEmpty {
                RingView(
                    fraction: 0,
                    provider: "",
                    lineWidth: 2.0,
                    isFailed: true,
                    holeColor: Theme.menuBarRingHole
                )
                .frame(width: 13, height: 13)

                Text("—")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(sortedProviders.enumerated()), id: \.element.id) { index, entry in
                    if index > 0 {
                        Text("·")
                            .foregroundStyle(.secondary)
                    }

                    providerReading(providerID: entry.id, state: entry.state)
                }
            }
        }
        .font(.system(size: 12, weight: .medium).monospacedDigit())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func providerReading(providerID: String, state: ProviderState) -> some View {
        let name = ProviderDisplay.displayName(for: providerID)
        switch state {
        case .ok(let usage):
            if let tightest = usage.tightestBucket {
                HStack(spacing: 4) {
                    RingView(
                        fraction: tightest.remainingFraction,
                        provider: providerID,
                        lineWidth: 2.0,
                        holeColor: Theme.menuBarRingHole
                    )
                    .frame(width: 13, height: 13)

                    Text("\(tightest.remainingPercent)")
                        .foregroundStyle(Theme.numberColor(for: tightest.severity))
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(name) \(tightest.remainingPercent) percent remaining")
            } else {
                failedReading(providerID: providerID, name: name)
            }
        case .failed:
            failedReading(providerID: providerID, name: name)
        }
    }

    private func failedReading(providerID: String, name: String) -> some View {
        HStack(spacing: 4) {
            RingView(
                fraction: 0,
                provider: providerID,
                lineWidth: 2.0,
                isFailed: true,
                holeColor: Theme.menuBarRingHole
            )
            .frame(width: 13, height: 13)

            Text("—")
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name) unavailable")
    }
}

private enum MenuBarPreviewFixtures {
    static let normal: [String: ProviderState] = [
        "claude": .ok(ProviderUsage(
            providerID: "claude",
            groups: [BucketGroup(name: nil, buckets: [
                Bucket(id: "session", label: "Session", remainingFraction: 0.57, resetsAt: nil),
                Bucket(id: "week", label: "This week", remainingFraction: 0.86, resetsAt: nil),
            ])],
            fetchedAt: .now
        )),
        "antigravity": .ok(ProviderUsage(
            providerID: "antigravity",
            groups: [BucketGroup(name: "Gemini Models", buckets: [
                Bucket(id: "5h", label: "5 hours", remainingFraction: 0.60, resetsAt: nil),
                Bucket(id: "weekly", label: "This week", remainingFraction: 0.90, resetsAt: nil),
            ])],
            fetchedAt: .now
        )),
    ]

    static let low: [String: ProviderState] = [
        "claude": .ok(ProviderUsage(
            providerID: "claude",
            groups: [BucketGroup(name: nil, buckets: [
                Bucket(id: "session", label: "Session", remainingFraction: 0.22, resetsAt: nil),
            ])],
            fetchedAt: .now
        )),
        "antigravity": .ok(ProviderUsage(
            providerID: "antigravity",
            groups: [BucketGroup(name: "Gemini Models", buckets: [
                Bucket(id: "5h", label: "5 hours", remainingFraction: 0.08, resetsAt: nil),
            ])],
            fetchedAt: .now
        )),
    ]

    static let failed: [String: ProviderState] = [
        "claude": .ok(ProviderUsage(
            providerID: "claude",
            groups: [BucketGroup(name: nil, buckets: [
                Bucket(id: "session", label: "Session", remainingFraction: 0.57, resetsAt: nil),
            ])],
            fetchedAt: .now
        )),
        "antigravity": .failed(message: "agy exited with status 1", lastGood: nil),
    ]
}

#Preview("MenuBarLabel · Normal · Light") {
    MenuBarLabel(states: MenuBarPreviewFixtures.normal)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .preferredColorScheme(.light)
}

#Preview("MenuBarLabel · Normal · Dark") {
    MenuBarLabel(states: MenuBarPreviewFixtures.normal)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .preferredColorScheme(.dark)
}

#Preview("MenuBarLabel · Low · Light") {
    MenuBarLabel(states: MenuBarPreviewFixtures.low)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .preferredColorScheme(.light)
}

#Preview("MenuBarLabel · Low · Dark") {
    MenuBarLabel(states: MenuBarPreviewFixtures.low)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .preferredColorScheme(.dark)
}

#Preview("MenuBarLabel · Failed · Light") {
    MenuBarLabel(states: MenuBarPreviewFixtures.failed)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .preferredColorScheme(.light)
}

#Preview("MenuBarLabel · Failed · Dark") {
    MenuBarLabel(states: MenuBarPreviewFixtures.failed)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .preferredColorScheme(.dark)
}
