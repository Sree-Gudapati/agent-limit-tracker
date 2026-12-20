import GaugeCore
import SwiftUI
import UserNotifications

struct SettingsView: View {
    @EnvironmentObject private var runtime: AppRuntime

    var body: some View {
        TabView(selection: $runtime.showAgents) {
            GeneralSettingsView(settings: runtime.generalSettings, compact: false)
                .tabItem { Label("General", systemImage: "gearshape") }.tag(false)
            AgentSettingsView()
                .tabItem { Label("Agents", systemImage: "cpu") }.tag(true)
        }
        .frame(width: 460, height: runtime.showAgents ? 560 : 380)
    }
}

/// Both presentations can be visible at once. Keep a single live copy of their settings.
@MainActor
final class GeneralSettings: ObservableObject {
    @Published var launchAtLogin = LoginItemManager.isEnabled
    @Published var preferences = NotificationPreferencesStore.load()
    @Published fileprivate var notificationStatus: NotificationStatus = .checking
}

struct GeneralSettingsView: View {
    @ObservedObject var settings: GeneralSettings
    let compact: Bool
    @State private var testFeedback: TestFeedback?
    @State private var isSendingTest = false
    private var preferences: NotificationPreferences { settings.preferences }
    private var notificationStatus: NotificationStatus { settings.notificationStatus }
    private var labelFont: Font { compact ? .caption : .body }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 10 : 16) {
            if compact {
                HStack {
                    Text("Settings").font(.subheadline.weight(.semibold))
                    Spacer()
                    permissionLabel
                }
                Divider()
            }

            Toggle(isOn: Binding(
                get: { settings.launchAtLogin },
                set: { enabled in
                    settings.launchAtLogin = enabled
                    LoginItemManager.setEnabled(enabled)
                }
            )) {
                Text("Launch at login")
                    .font(labelFont)
            }
            .toggleStyle(.switch)
            .controlSize(compact ? .mini : .regular)
            .settingsGroup(compact: compact)

            if compact { Divider() }

            VStack(alignment: .leading, spacing: compact ? 8 : 12) {
                HStack {
                    Text("Notifications")
                        .font(compact ? .caption.weight(.medium) : .headline)
                        .foregroundStyle(compact ? .secondary : .primary)
                    Spacer()
                    if !compact { permissionLabel }
                    if notificationStatus.canRequest {
                        Button("Request") {
                            Task {
                                let status = await NotificationManager.requestAuthorization()
                                settings.notificationStatus = NotificationStatus(status)
                                testFeedback = nil
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(compact ? .mini : .small)
                    } else if notificationStatus.isDenied {
                        Button("Open Settings") {
                            NotificationManager.openSystemSettings()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(compact ? .mini : .small)
                    }
                }

                VStack(alignment: .leading, spacing: compact ? 8 : 12) {
                    Toggle("Enable alerts", isOn: binding(\.isEnabled))
                        .font(labelFont)
                        .toggleStyle(.switch)
                        .controlSize(compact ? .mini : .regular)
                    if !compact { Divider() }
                    thresholds
                }
                .settingsGroup(compact: compact)
                testAlert
            }
        }
        .padding(compact ? 12 : 20)
        .frame(width: compact ? 270 : nil)
        .frame(maxWidth: compact ? nil : .infinity, maxHeight: compact ? nil : .infinity, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor))
        .task { await refreshStatus() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await refreshStatus() }
        }
    }

    private func refreshStatus() async {
        settings.launchAtLogin = LoginItemManager.isEnabled
        let status = await NotificationManager.authorizationStatus()
        if !Task.isCancelled { settings.notificationStatus = NotificationStatus(status) }
    }

    private var permissionLabel: some View {
        Text(notificationStatus.shortLabel)
            .font(compact ? .caption2 : .callout)
            .foregroundStyle(notificationStatus.isDenied ? Theme.critical : .secondary)
    }

    private var thresholds: some View {
        VStack(alignment: .leading, spacing: compact ? 6 : 10) {
            thresholdRow(
                title: "Warning",
                color: Theme.warning,
                isOn: binding(\.warningEnabled),
                percent: warningPercent,
                binding: warningPercentBinding,
                range: (criticalPercent + 5)...95
            )
            thresholdRow(
                title: "Critical",
                color: Theme.critical,
                isOn: binding(\.criticalEnabled),
                percent: criticalPercent,
                binding: criticalPercentBinding,
                range: 5...(warningPercent - 5)
            )
        }
        .disabled(!preferences.isEnabled)
        .opacity(preferences.isEnabled ? 1 : 0.5)
    }

    private var testAlert: some View {
        HStack(spacing: 8) {
            Button {
                Task {
                    isSendingTest = true
                    let result = await NotificationManager.sendTestNotification()
                    testFeedback = TestFeedback(result)
                    isSendingTest = false
                    await refreshStatus()
                }
            } label: {
                Text(isSendingTest ? "Sending…" : compact ? "Test alert" : "Send test alert")
                    .font(compact ? .caption2 : .body)
            }
            .buttonStyle(.bordered)
            .controlSize(compact ? .mini : .regular)
            .disabled(isSendingTest)

            if let testFeedback {
                Text(testFeedback.message)
                    .font(compact ? .caption2 : .callout)
                    .foregroundStyle(testFeedback.isError ? Theme.critical : .secondary)
                    .lineLimit(1)
            }
        }
        .padding(.top, 2)
    }

    private func thresholdRow(
        title: String,
        color: Color,
        isOn: Binding<Bool>,
        percent: Int,
        binding: Binding<Int>,
        range: ClosedRange<Int>
    ) -> some View {
        HStack(spacing: 6) {
            Toggle(isOn: isOn) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(color)
                        .frame(width: 6, height: 6)
                    Text(title)
                        .font(labelFont)
                }
            }
            .toggleStyle(.checkbox)
            .controlSize(compact ? .small : .regular)

            Spacer()

            HStack(spacing: 4) {
                Text("\(percent)%")
                    .font(labelFont.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: compact ? 30 : 40, alignment: .trailing)

                Stepper("\(title) threshold", value: binding, in: range, step: 5)
                    .labelsHidden()
                    .controlSize(compact ? .mini : .regular)
            }
            .disabled(!isOn.wrappedValue)
            .opacity(isOn.wrappedValue ? 1 : 0.45)
        }
    }

    private var warningPercent: Int {
        max(10, min(95, Int((preferences.warningThreshold * 100).rounded())))
    }

    private var criticalPercent: Int {
        max(5, min(warningPercent - 5, Int((preferences.criticalThreshold * 100).rounded())))
    }

    private var warningPercentBinding: Binding<Int> {
        Binding(
            get: { warningPercent },
            set: { newValue in
                let clamped = max(criticalPercent + 5, min(95, newValue))
                updatePreferences { $0.warningThreshold = Double(clamped) / 100.0 }
            }
        )
    }

    private var criticalPercentBinding: Binding<Int> {
        Binding(
            get: { criticalPercent },
            set: { newValue in
                let clamped = max(5, min(warningPercent - 5, newValue))
                updatePreferences { $0.criticalThreshold = Double(clamped) / 100.0 }
            }
        )
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<NotificationPreferences, Value>) -> Binding<Value> {
        Binding(
            get: { preferences[keyPath: keyPath] },
            set: { newValue in
                updatePreferences { $0[keyPath: keyPath] = newValue }
            }
        )
    }

    private func updatePreferences(_ mutate: (inout NotificationPreferences) -> Void) {
        var updated = preferences
        mutate(&updated)
        updated = NotificationPreferences(
            isEnabled: updated.isEnabled,
            warningEnabled: updated.warningEnabled,
            criticalEnabled: updated.criticalEnabled,
            warningThreshold: updated.warningThreshold,
            criticalThreshold: updated.criticalThreshold
        )
        settings.preferences = updated
        NotificationPreferencesStore.save(updated)
    }
}

private extension View {
    @ViewBuilder func settingsGroup(compact: Bool) -> some View {
        if compact {
            self
        } else {
            GroupBox { self.frame(maxWidth: .infinity, alignment: .leading).padding(6) }
        }
    }
}

private struct TestFeedback {
    let message: String
    let isError: Bool

    init(_ result: TestNotificationResult) {
        switch result {
        case .sent:
            message = "Sent"
            isError = false
        case .denied:
            message = "Denied in System Settings"
            isError = true
        case .notAuthorized:
            message = "Request permission first"
            isError = true
        case .unavailable:
            message = "Run from Gauge.app"
            isError = true
        case .failed(let detail):
            message = detail
            isError = true
        }
    }
}

fileprivate enum NotificationStatus {
    case checking
    case status(UNAuthorizationStatus)
    case unsupported

    init(_ authorizationStatus: UNAuthorizationStatus?) {
        if let authorizationStatus {
            self = .status(authorizationStatus)
        } else {
            self = .unsupported
        }
    }

    var isDenied: Bool {
        if case .status(.denied) = self {
            return true
        }
        return false
    }

    var canRequest: Bool {
        if case .status(.notDetermined) = self {
            return true
        }
        return false
    }

    var shortLabel: String {
        switch self {
        case .checking:
            return "Checking…"
        case .unsupported:
            return "App bundle required"
        case .status(let authorizationStatus):
            switch authorizationStatus {
            case .authorized:
                return "Allowed"
            case .provisional:
                return "Provisional"
            case .ephemeral:
                return "Ephemeral"
            case .denied:
                return "Denied"
            case .notDetermined:
                return "Not requested"
            @unknown default:
                return "Unknown"
            }
        }
    }
}

#Preview("SettingsView · Light") {
    SettingsView().environmentObject(AppRuntime())
        .preferredColorScheme(.light)
}

#Preview("SettingsView · Dark") {
    SettingsView().environmentObject(AppRuntime())
        .preferredColorScheme(.dark)
}
