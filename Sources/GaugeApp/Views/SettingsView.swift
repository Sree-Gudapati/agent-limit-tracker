import GaugeCore
import SwiftUI
import UserNotifications

/// Compact settings view matching `PanelView`'s popover aesthetic.
/// Used both in the hover-triggered footer popover and in the `Settings` scene.
struct SettingsView: View {
    @State private var launchAtLogin = LoginItemManager.isEnabled
    @State private var preferences = NotificationPreferencesStore.load()
    @State private var notificationStatus: NotificationStatus = .checking
    @State private var testFeedback: TestFeedback?
    @State private var isSendingTest = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Settings")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(notificationStatus.shortLabel)
                    .font(.caption2)
                    .foregroundStyle(notificationStatus.isDenied ? Theme.critical : .secondary)
            }

            Divider()

            Toggle(isOn: Binding(
                get: { launchAtLogin },
                set: { enabled in
                    launchAtLogin = enabled
                    LoginItemManager.setEnabled(enabled)
                }
            )) {
                Text("Launch at login")
                    .font(.caption)
            }
            .toggleStyle(.switch)
            .controlSize(.mini)

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Notifications")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if notificationStatus.canRequest {
                        Button("Request") {
                            Task {
                                let status = await NotificationManager.requestAuthorization()
                                notificationStatus = NotificationStatus(status)
                                testFeedback = nil
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    } else if notificationStatus.isDenied {
                        Button("Open Settings") {
                            NotificationManager.openSystemSettings()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }

                Toggle(isOn: binding(\.isEnabled)) {
                    Text("Enable alerts")
                        .font(.caption)
                }
                .toggleStyle(.switch)
                .controlSize(.mini)

                VStack(alignment: .leading, spacing: 6) {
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

                HStack(spacing: 8) {
                    Button {
                        Task {
                            isSendingTest = true
                            let result = await NotificationManager.sendTestNotification()
                            testFeedback = TestFeedback(result)
                            isSendingTest = false
                            let status = await NotificationManager.authorizationStatus()
                            notificationStatus = NotificationStatus(status)
                        }
                    } label: {
                        Text(isSendingTest ? "Sending…" : "Test alert")
                            .font(.caption2)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(isSendingTest)

                    if let testFeedback {
                        Text(testFeedback.message)
                            .font(.caption2)
                            .foregroundStyle(testFeedback.isError ? Theme.critical : .secondary)
                            .lineLimit(1)
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(12)
        .frame(width: 270)
        .background(Color(nsColor: .windowBackgroundColor))
        .task {
            launchAtLogin = LoginItemManager.isEnabled
            preferences = NotificationPreferencesStore.load()
            let status = await NotificationManager.authorizationStatus()
            notificationStatus = NotificationStatus(status)
        }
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
                        .font(.caption)
                }
            }
            .toggleStyle(.checkbox)
            .controlSize(.small)

            Spacer()

            HStack(spacing: 4) {
                Text("\(percent)%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 30, alignment: .trailing)

                Stepper("", value: binding, in: range, step: 5)
                    .labelsHidden()
                    .controlSize(.mini)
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
        preferences = updated
        NotificationPreferencesStore.save(updated)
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

private enum NotificationStatus {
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
    SettingsView()
        .preferredColorScheme(.light)
}

#Preview("SettingsView · Dark") {
    SettingsView()
        .preferredColorScheme(.dark)
}
