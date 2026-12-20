import SwiftUI

/// Horizontal quota progress bar for the panel.
///
/// - Claude: flat `Theme.claude` fill on a 20%-opacity track of the same hue.
/// - Antigravity: `LinearGradient` using `Theme.antigravityStops` **pinned to the full
///   track width** and masked to `fraction`, so each stop stays at a fixed position along
///   the track regardless of remaining quota (the inverse of `RingView`).
struct GradientBar: View {
    let fraction: Double
    let provider: String
    var height: CGFloat = 6

    private var clampedFraction: Double {
        min(max(fraction, 0.0), 1.0)
    }

    var body: some View {
        GeometryReader { proxy in
            let fullWidth = proxy.size.width
            let fillWidth = max(0, fullWidth * clampedFraction)

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(trackColor)
                    .frame(width: fullWidth, height: proxy.size.height)

                if fillWidth > 0 {
                    fullWidthFill
                        .frame(width: fullWidth, height: proxy.size.height)
                        .mask(alignment: .leading) {
                            Capsule()
                                .frame(width: fillWidth, height: proxy.size.height)
                        }
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var fullWidthFill: some View {
        switch provider {
        case "claude":
            Rectangle()
                .fill(Theme.claude)
        case "antigravity":
            LinearGradient(
                colors: Theme.antigravityStops,
                startPoint: .leading,
                endPoint: .trailing
            )
        default:
            Rectangle()
                .fill(provider == "codex" ? Theme.codex : Color.accentColor)
        }
    }

    private var trackColor: Color {
        switch provider {
        case "claude":
            Theme.claude.opacity(0.20)
        case "codex":
            Theme.codex.opacity(0.20)
        case "antigravity":
            Color.primary.opacity(0.12)
        default:
            Color.secondary.opacity(0.18)
        }
    }
}

#Preview("GradientBar · Normal · Light") {
    VStack(spacing: 12) {
        GradientBar(fraction: 0.57, provider: "claude")
        GradientBar(fraction: 0.60, provider: "antigravity")
        GradientBar(fraction: 0.90, provider: "antigravity")
    }
    .frame(width: 276)
    .padding()
    .preferredColorScheme(.light)
}

#Preview("GradientBar · Normal · Dark") {
    VStack(spacing: 12) {
        GradientBar(fraction: 0.57, provider: "claude")
        GradientBar(fraction: 0.60, provider: "antigravity")
        GradientBar(fraction: 0.90, provider: "antigravity")
    }
    .frame(width: 276)
    .padding()
    .preferredColorScheme(.dark)
}

#Preview("GradientBar · Low · Light") {
    VStack(spacing: 12) {
        GradientBar(fraction: 0.22, provider: "claude")
        GradientBar(fraction: 0.25, provider: "antigravity")
        GradientBar(fraction: 0.08, provider: "antigravity")
    }
    .frame(width: 276)
    .padding()
    .preferredColorScheme(.light)
}

#Preview("GradientBar · Low · Dark") {
    VStack(spacing: 12) {
        GradientBar(fraction: 0.22, provider: "claude")
        GradientBar(fraction: 0.25, provider: "antigravity")
        GradientBar(fraction: 0.08, provider: "antigravity")
    }
    .frame(width: 276)
    .padding()
    .preferredColorScheme(.dark)
}

#Preview("GradientBar · Empty (Failed) · Light") {
    VStack(spacing: 12) {
        GradientBar(fraction: 0.0, provider: "claude")
        GradientBar(fraction: 0.0, provider: "antigravity")
    }
    .frame(width: 276)
    .padding()
    .preferredColorScheme(.light)
}

#Preview("GradientBar · Empty (Failed) · Dark") {
    VStack(spacing: 12) {
        GradientBar(fraction: 0.0, provider: "claude")
        GradientBar(fraction: 0.0, provider: "antigravity")
    }
    .frame(width: 276)
    .padding()
    .preferredColorScheme(.dark)
}
