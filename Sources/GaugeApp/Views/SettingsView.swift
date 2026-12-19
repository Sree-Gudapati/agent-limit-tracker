import SwiftUI

/// Minimal settings placeholder view. Configuration controls (binary overrides,
/// poll interval, thresholds, launch-at-login, notifications) are wired in a later task.
struct SettingsView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Gauge Settings")
                .font(.title2.weight(.semibold))

            Text("Configuration options will be available here.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(20)
        .frame(width: 340, height: 140)
    }
}

#Preview("SettingsView · Light") {
    SettingsView()
        .preferredColorScheme(.light)
}

#Preview("SettingsView · Dark") {
    SettingsView()
        .preferredColorScheme(.dark)
}
