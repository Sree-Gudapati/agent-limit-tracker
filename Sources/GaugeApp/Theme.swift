import AppKit
import GaugeCore
import SwiftUI

/// Brand palettes, severity colours, and semantic ring-hole backgrounds for the menu bar UI.
enum Theme {
    /// Claude brand orange (`#D97757`).
    static let claude = Color(hex: 0xD97757)

    /// Antigravity sweep gradient stops (`#FF9A2B`, `#FF4E6A`, `#8B5CF6`, `#3B82F6`, `#22C55E`).
    static let antigravityStops: [Color] = [
        Color(hex: 0xFF9A2B),
        Color(hex: 0xFF4E6A),
        Color(hex: 0x8B5CF6),
        Color(hex: 0x3B82F6),
        Color(hex: 0x22C55E),
    ]

    /// Warning threshold amber (`#F0B232`).
    static let warning = Color(hex: 0xF0B232)

    /// Critical threshold red (`#F26D6D`).
    static let critical = Color(hex: 0xF26D6D)

    /// Opaque semantic ring centre hole for the popover panel (adapts to light/dark mode).
    static let panelRingHole = Color(nsColor: .windowBackgroundColor)

    /// Transparent ring centre hole for the menu bar label.
    static let menuBarRingHole = Color.clear

    /// Text colour for a bucket's remaining percentage based on its `Severity`.
    static func numberColor(for severity: Severity) -> Color {
        switch severity {
        case .normal:
            .primary
        case .warning:
            warning
        case .critical:
            critical
        }
    }
}

private extension Color {
    init(hex: UInt32) {
        let red = Double((hex >> 16) & 0xFF) / 255.0
        let green = Double((hex >> 8) & 0xFF) / 255.0
        let blue = Double(hex & 0xFF) / 255.0
        self.init(red: red, green: green, blue: blue)
    }
}
