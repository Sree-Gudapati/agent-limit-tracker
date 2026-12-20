import SwiftUI
import UserNotifications

struct SettingsView: View {
    @EnvironmentObject private var runtime: AppRuntime
    @State private var launchAtLogin = LoginItemManager.isEnabled
    @State private var notificationStatus: NotificationStatus = .checking

    var body: some View {
        TabView(selection: $runtime.showAgents) {
            general
                .tabItem { Label("General", systemImage: "gearshape") }.tag(false)
            AgentSettingsView()
                .tabItem { Label("Agents", systemImage: "cpu") }.tag(true)
        }
        .frame(width: 460, height: runtime.showAgents ? 560 : 200)
    }

    private var general: some View {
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
    SettingsView().environmentObject(AppRuntime())
        .preferredColorScheme(.light)
}

#Preview("SettingsView · Dark") {
    SettingsView().environmentObject(AppRuntime())
        .preferredColorScheme(.dark)
}
