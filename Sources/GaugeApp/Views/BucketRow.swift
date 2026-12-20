import GaugeCore
import SwiftUI

extension Bucket {
    /// Rounded whole-percent remaining value used consistently across panel and menu bar views.
    var remainingPercent: Int {
        Int((remainingFraction * 100).rounded())
    }
}

/// Displays a single quota bucket with its label, severity-coloured percentage,
/// horizontal `GradientBar`, and optional reset timestamp line.
struct BucketRow: View {
    let bucket: Bucket
    let provider: String
    var now: Date = .now

    private var resetLine: String? {
        guard
            let relative = ResetFormatter.relative(bucket.resetsAt, now: now),
            let absolute = ResetFormatter.absolute(bucket.resetsAt)
        else {
            return nil
        }
        return "resets \(relative) · \(absolute)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(bucket.label)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Spacer()

                Text("\(bucket.remainingPercent)% remaining")
                    .font(.callout.weight(.medium).monospacedDigit())
                    .foregroundStyle(Theme.numberColor(for: bucket.severity))
            }

            GradientBar(fraction: bucket.remainingFraction, provider: provider)

            if let resetLine {
                Text(resetLine)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

#Preview("BucketRow · Normal · Light") {
    let now = Date()
    VStack(spacing: 14) {
        BucketRow(
            bucket: Bucket(id: "session", label: "Session", remainingFraction: 0.57, resetsAt: now.addingTimeInterval(2 * 3600 + 20 * 60)),
            provider: "claude",
            now: now
        )
        BucketRow(
            bucket: Bucket(id: "5h", label: "5 hours", remainingFraction: 0.60, resetsAt: now.addingTimeInterval(4 * 3600 + 15 * 60)),
            provider: "antigravity",
            now: now
        )
    }
    .frame(width: 276)
    .padding()
    .preferredColorScheme(.light)
}

#Preview("BucketRow · Normal · Dark") {
    let now = Date()
    VStack(spacing: 14) {
        BucketRow(
            bucket: Bucket(id: "session", label: "Session", remainingFraction: 0.57, resetsAt: now.addingTimeInterval(2 * 3600 + 20 * 60)),
            provider: "claude",
            now: now
        )
        BucketRow(
            bucket: Bucket(id: "5h", label: "5 hours", remainingFraction: 0.60, resetsAt: now.addingTimeInterval(4 * 3600 + 15 * 60)),
            provider: "antigravity",
            now: now
        )
    }
    .frame(width: 276)
    .padding()
    .preferredColorScheme(.dark)
}

#Preview("BucketRow · Low · Light") {
    let now = Date()
    VStack(spacing: 14) {
        BucketRow(
            bucket: Bucket(id: "session", label: "Session", remainingFraction: 0.22, resetsAt: now.addingTimeInterval(95 * 60)),
            provider: "claude",
            now: now
        )
        BucketRow(
            bucket: Bucket(id: "5h", label: "5 hours", remainingFraction: 0.08, resetsAt: now.addingTimeInterval(41 * 60)),
            provider: "antigravity",
            now: now
        )
    }
    .frame(width: 276)
    .padding()
    .preferredColorScheme(.light)
}

#Preview("BucketRow · Low · Dark") {
    let now = Date()
    VStack(spacing: 14) {
        BucketRow(
            bucket: Bucket(id: "session", label: "Session", remainingFraction: 0.22, resetsAt: now.addingTimeInterval(95 * 60)),
            provider: "claude",
            now: now
        )
        BucketRow(
            bucket: Bucket(id: "5h", label: "5 hours", remainingFraction: 0.08, resetsAt: now.addingTimeInterval(41 * 60)),
            provider: "antigravity",
            now: now
        )
    }
    .frame(width: 276)
    .padding()
    .preferredColorScheme(.dark)
}

#Preview("BucketRow · No Reset (Failed Parse) · Light") {
    VStack(spacing: 14) {
        BucketRow(
            bucket: Bucket(id: "session", label: "Session", remainingFraction: 0.44, resetsAt: nil),
            provider: "claude"
        )
    }
    .frame(width: 276)
    .padding()
    .preferredColorScheme(.light)
}

#Preview("BucketRow · No Reset (Failed Parse) · Dark") {
    VStack(spacing: 14) {
        BucketRow(
            bucket: Bucket(id: "session", label: "Session", remainingFraction: 0.44, resetsAt: nil),
            provider: "claude"
        )
    }
    .frame(width: 276)
    .padding()
    .preferredColorScheme(.dark)
}
