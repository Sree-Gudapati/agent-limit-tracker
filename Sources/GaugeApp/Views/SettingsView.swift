import SwiftUI
import UserNotifications

/// Minimal settings view exposing launch-at-login and read-only notification authorization status.
struct SettingsView: View {
    @State private var launchAtLogin = LoginItemManager.isEnabled
    @State private var notificationStatus: NotificationStatus = .checking

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Gauge Settings")
                .font(.title2.weight(.semibold))

            Toggle("Launch at login", isOn: Binding(
                get: { launchAtLogin },
                set: { enabled in
                    launchAtLogin = enabled
                    LoginItemManager.setEnabled(enabled)
                }
            ))

            LabeledContent("Notifications") {
                Text(notificationStatus.label)
                    .foregroundStyle(notificationStatus.isDenied ? Theme.critical : .secondary)
                    .multilineTextAlignment(.trailing)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(20)
        .frame(width: 380, height: 160)
        .task {
            launchAtLogin = LoginItemManager.isEnabled
            let status = await NotificationManager.authorizationStatus()
            notificationStatus = NotificationStatus(status)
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

    var label: String {
        switch self {
        case .checking:
            return "Checking…"
        case .unsupported:
            return "Unavailable outside app bundle"
        case .status(let authorizationStatus):
            switch authorizationStatus {
            case .authorized:
                return "Allowed"
            case .provisional:
                return "Allowed (Provisional)"
            case .ephemeral:
                return "Allowed (Ephemeral)"
            case .denied:
                return "Denied — enable in System Settings"
            case .notDetermined:
                return "Not requested yet"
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
