import SwiftUI

/// Circular quota gauge ring.
///
/// - Claude: solid `Theme.claude` `.trim` arc on a 20%-opacity track of the same hue.
/// - Antigravity: all five `Theme.antigravityStops` **compressed** into the live arc by
///   multiplying stop locations by `fraction`, so the full spectrum stays visible even at
///   low remaining fractions (the inverse of `GradientBar`).
/// - Failed: muted grey full-circle ring with no live arc.
struct RingView: View {
    let fraction: Double
    let provider: String
    var lineWidth: CGFloat = 2.0
    var isFailed: Bool = false
    var holeColor: Color = Theme.menuBarRingHole

    private var clampedFraction: Double {
        min(max(fraction, 0.0), 1.0)
    }

    var body: some View {
        ZStack {
            Circle()
                .inset(by: lineWidth / 2)
                .fill(holeColor)

            if isFailed {
                Circle()
                    .stroke(Color.secondary.opacity(0.45), lineWidth: lineWidth)
            } else {
                Circle()
                    .stroke(trackColor, lineWidth: lineWidth)

                if clampedFraction > 0 {
                    activeArc
                        .rotationEffect(.degrees(-90))
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var activeArc: some View {
        switch provider {
        case "claude", "codex":
            Circle()
                .trim(from: 0, to: clampedFraction)
                .stroke(
                    provider == "codex" ? Theme.codex : Theme.claude,
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
        case "antigravity":
            Circle()
                .trim(from: 0, to: clampedFraction)
                .stroke(
                    antigravityGradient,
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
        default:
            Circle()
                .trim(from: 0, to: clampedFraction)
                .stroke(
                    Color.accentColor,
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
        }
    }

    private var trackColor: Color {
        switch provider {
        case "claude":
            Theme.claude.opacity(0.20)
        case "codex":
            Theme.codex.opacity(0.20)
        case "antigravity":
            Color.primary.opacity(0.15)
        default:
            Color.secondary.opacity(0.22)
        }
    }

    /// Angular gradient whose five stop positions are scaled by `clampedFraction`,
    /// compressing the entire brand spectrum into the live arc `[0, clampedFraction]`.
    private var antigravityGradient: AngularGradient {
        let colors = Theme.antigravityStops
        let maxIndex = Double(max(colors.count - 1, 1))
        var stops = colors.enumerated().map { index, color in
            Gradient.Stop(color: color, location: (Double(index) / maxIndex) * clampedFraction)
        }

        // For partial arcs, hold the last stop across the end cap and switch cleanly
        // to the first stop before 1.0 so round line caps keep matching colors at 12 o'clock.
        if clampedFraction < 0.92, let first = colors.first, let last = colors.last {
            let split = (clampedFraction + 1.0) / 2.0
            stops.append(Gradient.Stop(color: last, location: split))
            stops.append(Gradient.Stop(color: first, location: split))
            stops.append(Gradient.Stop(color: first, location: 1.0))
        }

        return AngularGradient(
            gradient: Gradient(stops: stops),
            center: .center,
            startAngle: .degrees(0),
            endAngle: .degrees(360)
        )
    }
}

#Preview("RingView · Normal · Light") {
    HStack(spacing: 16) {
        RingView(fraction: 0.57, provider: "claude", lineWidth: 2.5, holeColor: Theme.panelRingHole)
            .frame(width: 24, height: 24)
        RingView(fraction: 0.60, provider: "antigravity", lineWidth: 2.5, holeColor: Theme.panelRingHole)
            .frame(width: 24, height: 24)
        RingView(fraction: 0.57, provider: "claude", lineWidth: 2.0)
            .frame(width: 13, height: 13)
        RingView(fraction: 0.60, provider: "antigravity", lineWidth: 2.0)
            .frame(width: 13, height: 13)
    }
    .padding()
    .preferredColorScheme(.light)
}

#Preview("RingView · Normal · Dark") {
    HStack(spacing: 16) {
        RingView(fraction: 0.57, provider: "claude", lineWidth: 2.5, holeColor: Theme.panelRingHole)
            .frame(width: 24, height: 24)
        RingView(fraction: 0.60, provider: "antigravity", lineWidth: 2.5, holeColor: Theme.panelRingHole)
            .frame(width: 24, height: 24)
        RingView(fraction: 0.57, provider: "claude", lineWidth: 2.0)
            .frame(width: 13, height: 13)
        RingView(fraction: 0.60, provider: "antigravity", lineWidth: 2.0)
            .frame(width: 13, height: 13)
    }
    .padding()
    .preferredColorScheme(.dark)
}

#Preview("RingView · Low · Light") {
    HStack(spacing: 16) {
        RingView(fraction: 0.18, provider: "claude", lineWidth: 2.5, holeColor: Theme.panelRingHole)
            .frame(width: 24, height: 24)
        RingView(fraction: 0.18, provider: "antigravity", lineWidth: 2.5, holeColor: Theme.panelRingHole)
            .frame(width: 24, height: 24)
        RingView(fraction: 0.08, provider: "claude", lineWidth: 2.0)
            .frame(width: 13, height: 13)
        RingView(fraction: 0.08, provider: "antigravity", lineWidth: 2.0)
            .frame(width: 13, height: 13)
    }
    .padding()
    .preferredColorScheme(.light)
}

#Preview("RingView · Low · Dark") {
    HStack(spacing: 16) {
        RingView(fraction: 0.18, provider: "claude", lineWidth: 2.5, holeColor: Theme.panelRingHole)
            .frame(width: 24, height: 24)
        RingView(fraction: 0.18, provider: "antigravity", lineWidth: 2.5, holeColor: Theme.panelRingHole)
            .frame(width: 24, height: 24)
        RingView(fraction: 0.08, provider: "claude", lineWidth: 2.0)
            .frame(width: 13, height: 13)
        RingView(fraction: 0.08, provider: "antigravity", lineWidth: 2.0)
            .frame(width: 13, height: 13)
    }
    .padding()
    .preferredColorScheme(.dark)
}

#Preview("RingView · Failed · Light") {
    HStack(spacing: 16) {
        RingView(fraction: 0, provider: "claude", lineWidth: 2.5, isFailed: true, holeColor: Theme.panelRingHole)
            .frame(width: 24, height: 24)
        RingView(fraction: 0, provider: "antigravity", lineWidth: 2.0, isFailed: true)
            .frame(width: 13, height: 13)
    }
    .padding()
    .preferredColorScheme(.light)
}

#Preview("RingView · Failed · Dark") {
    HStack(spacing: 16) {
        RingView(fraction: 0, provider: "claude", lineWidth: 2.5, isFailed: true, holeColor: Theme.panelRingHole)
            .frame(width: 24, height: 24)
        RingView(fraction: 0, provider: "antigravity", lineWidth: 2.0, isFailed: true)
            .frame(width: 13, height: 13)
    }
    .padding()
    .preferredColorScheme(.dark)
}
