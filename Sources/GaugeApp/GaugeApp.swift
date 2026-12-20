import AppKit
import Foundation
import GaugeCore
import ServiceManagement
import SwiftUI
import UserNotifications

enum DefaultsKey {
    static let claudeBinaryOverride = "claudeBinaryOverride"
    static let agyBinaryOverride = "agyBinaryOverride"
    static let codexBinaryOverride = "codexBinaryOverride"
    static let disabledAgents = "disabledAgents"
    static let localAgents = "localAgents"
    static let hasRequestedNotificationAuth = "hasRequestedNotificationAuth"
    static let launchAtLogin = "launchAtLogin"
    static let notificationsEnabled = "notificationsEnabled"
    static let warningNotificationsEnabled = "warningNotificationsEnabled"
    static let criticalNotificationsEnabled = "criticalNotificationsEnabled"
    static let warningThreshold = "warningThreshold"
    static let criticalThreshold = "criticalThreshold"
}

enum NotificationPreferencesStore {
    static func load(from defaults: UserDefaults = .standard) -> NotificationPreferences {
        let isEnabled = defaults.object(forKey: DefaultsKey.notificationsEnabled) == nil
            ? true
            : defaults.bool(forKey: DefaultsKey.notificationsEnabled)
        let warningEnabled = defaults.object(forKey: DefaultsKey.warningNotificationsEnabled) == nil
            ? true
            : defaults.bool(forKey: DefaultsKey.warningNotificationsEnabled)
        let criticalEnabled = defaults.object(forKey: DefaultsKey.criticalNotificationsEnabled) == nil
            ? true
            : defaults.bool(forKey: DefaultsKey.criticalNotificationsEnabled)
        let warningThreshold = defaults.object(forKey: DefaultsKey.warningThreshold) == nil
            ? NotificationPreferences.defaultWarningThreshold
            : defaults.double(forKey: DefaultsKey.warningThreshold)
        let criticalThreshold = defaults.object(forKey: DefaultsKey.criticalThreshold) == nil
            ? NotificationPreferences.defaultCriticalThreshold
            : defaults.double(forKey: DefaultsKey.criticalThreshold)

        return NotificationPreferences(
            isEnabled: isEnabled,
            warningEnabled: warningEnabled,
            criticalEnabled: criticalEnabled,
            warningThreshold: warningThreshold,
            criticalThreshold: criticalThreshold
        )
    }

    static func save(_ preferences: NotificationPreferences, to defaults: UserDefaults = .standard) {
        defaults.set(preferences.isEnabled, forKey: DefaultsKey.notificationsEnabled)
        defaults.set(preferences.warningEnabled, forKey: DefaultsKey.warningNotificationsEnabled)
        defaults.set(preferences.criticalEnabled, forKey: DefaultsKey.criticalNotificationsEnabled)
        defaults.set(preferences.warningThreshold, forKey: DefaultsKey.warningThreshold)
        defaults.set(preferences.criticalThreshold, forKey: DefaultsKey.criticalThreshold)
    }
}

@main
struct GaugeApp: App {
    @StateObject private var runtime = AppRuntime()

    var body: some Scene {
        MenuBarExtra {
            PanelContainerView(coordinator: runtime.coordinator, runtime: runtime)
        } label: {
            MenuBarLabel(coordinator: runtime.coordinator)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environmentObject(runtime)
        }
    }
}

/// Wraps `PanelView` with panel-open staleness refresh and Settings window activation.
private struct PanelContainerView: View {
    @ObservedObject var coordinator: UsageCoordinator
    @ObservedObject var runtime: AppRuntime
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        PanelView(
            coordinator: coordinator,
            runtime: runtime,
            onAdd: { runtime.rescan() },
            onConnectFile: { name in
                runtime.draftHarnessName = name
                runtime.showAgents = true
                NSApp.activate()
                openSettings()
            },
            onOpenSettings: {
                runtime.showAgents = false
                NSApp.activate()
                openSettings()
            }
        )
        .background(
            WindowKeyObserver {
                runtime.rescan()
                Task {
                    await coordinator.refreshIfStale(olderThan: 60)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        )
    }
}

/// Observes `NSWindow.didBecomeKeyNotification` on its enclosing window so `MenuBarExtra(.window)`
/// triggers callbacks on every reopen even when SwiftUI retains the hosting view across closes.
private struct WindowKeyObserver: NSViewRepresentable {
    let onBecomeKey: () -> Void

    func makeNSView(context: Context) -> ObserverView {
        ObserverView(onBecomeKey: onBecomeKey)
    }

    func updateNSView(_ nsView: ObserverView, context: Context) {
        nsView.onBecomeKey = onBecomeKey
    }

    final class ObserverView: NSView {
        var onBecomeKey: () -> Void
        private weak var observedWindow: NSWindow?

        init(onBecomeKey: @escaping () -> Void) {
            self.onBecomeKey = onBecomeKey
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) is not supported")
        }

        deinit {
            NotificationCenter.default.removeObserver(
                self,
                name: NSWindow.didBecomeKeyNotification,
                object: nil
            )
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()

            guard window !== observedWindow else { return }

            if let observedWindow {
                NotificationCenter.default.removeObserver(
                    self,
                    name: NSWindow.didBecomeKeyNotification,
                    object: observedWindow
                )
            }

            observedWindow = window

            guard let window else { return }

            NotificationCenter.default.addObserver(
                self,
                selector: #selector(windowDidBecomeKey),
                name: NSWindow.didBecomeKeyNotification,
                object: window
            )

            // Handle the case where the view attaches after the window already became key.
            if window.isKeyWindow {
                onBecomeKey()
            }
        }

        @objc private func windowDidBecomeKey() {
            onBecomeKey()
        }
    }
}

/// Owns the live `UsageCoordinator` and wires app-lifecycle concerns that must run
/// even when the `MenuBarExtra` popover has never been opened.
@MainActor
final class AppRuntime: ObservableObject {
    static let pollInterval: Duration = .seconds(300)
    static let pollTolerance: Duration = .seconds(15)

    let coordinator: UsageCoordinator
    let generalSettings = GeneralSettings()
    @Published private(set) var discovery: AgentDiscovery
    @Published var showAgents = false
    /// Set by the panel's Add page to open the custom-harness form, prefilled with this name.
    @Published var draftHarnessName: String?

    private let defaults: UserDefaults
    private var hasStarted = false
    nonisolated(unsafe) private var launchObserver: NSObjectProtocol?
    nonisolated(unsafe) private var wakeObserver: NSObjectProtocol?
    nonisolated(unsafe) private var pollTask: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let agents = Self.discover(defaults)
        self.discovery = agents
        self.coordinator = Self.makeCoordinator(agents)

        launchObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didFinishLaunchingNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.startIfNeeded()
            }
        }
    }

    deinit {
        pollTask?.cancel()
        if let launchObserver {
            NotificationCenter.default.removeObserver(launchObserver)
        }
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
    }

    private func startIfNeeded() {
        guard !hasStarted else { return }
        hasStarted = true

        if let launchObserver {
            NotificationCenter.default.removeObserver(launchObserver)
            self.launchObserver = nil
        }

        LoginItemManager.sync(with: defaults)
        NotificationManager.configureDelegate()

        let defaults = self.defaults
        Task {
            await NotificationManager.requestAuthorizationIfNeeded(defaults: defaults)
        }

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.rescan()
                await self?.coordinator.refresh()
            }
        }

        // Kick off an initial refresh immediately, then poll every 300s.
        // Using Task.sleep instead of Timer keeps @MainActor isolation clean
        // and avoids RunLoop mode quirks while menus are open.
        pollTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.coordinator.refresh()

            while !Task.isCancelled {
                try? await Task.sleep(for: Self.pollInterval, tolerance: Self.pollTolerance)
                guard !Task.isCancelled else { break }
                self.rescan()
                await self.coordinator.refresh()
            }
        }
    }

    private static func discover(_ defaults: UserDefaults) -> AgentDiscovery {
        let data = defaults.data(forKey: DefaultsKey.localAgents) ?? Data()
        let local = (try? JSONDecoder().decode([LocalAgent].self, from: data)) ?? []
        return AgentDiscovery(resolver: makeResolver(defaults: defaults),
                              disabled: Set(defaults.stringArray(forKey: DefaultsKey.disabledAgents) ?? []),
                              local: local)
    }

    func rescan() {
        let next = Self.discover(defaults)
        guard next != discovery else { return }
        discovery = next
        coordinator.replaceAdapters(next.adapters())
        Task { await coordinator.refresh() }
    }

    func setEnabled(_ enabled: Bool, id: String) {
        var disabled = discovery.disabled
        if enabled { disabled.remove(id) } else { disabled.insert(id) }
        defaults.set(Array(disabled), forKey: DefaultsKey.disabledAgents)
        rescan()
    }

    func setExecutable(_ url: URL?, for id: String) {
        guard let command = AgentDiscovery.commands[id] else { return }
        defaults.set(url?.path, forKey: command + "BinaryOverride")
        setEnabled(true, id: id)
    }

    func add(_ agent: LocalAgent) throws {
        let names = AgentDiscovery.commands.keys.map(ProviderDisplay.displayName) + discovery.local.map(\.name)
        if names.contains(where: { $0.caseInsensitiveCompare(agent.name) == .orderedSame }) ||
            discovery.local.contains(where: { $0.file == agent.file }) {
            throw CocoaError(.fileWriteFileExists)
        }
        defaults.set(try JSONEncoder().encode(discovery.local + [agent]), forKey: DefaultsKey.localAgents)
        setEnabled(true, id: agent.id)
    }

    func remove(_ agent: LocalAgent) {
        let remaining = discovery.local.filter { $0.id != agent.id }
        defaults.set(try? JSONEncoder().encode(remaining), forKey: DefaultsKey.localAgents)
        setEnabled(true, id: agent.id)
    }

    private static func makeCoordinator(_ agents: AgentDiscovery) -> UsageCoordinator {
        let supportDirectory = applicationSupportDirectory()
        let cache = UsageCache(directory: supportDirectory)
        let sampleLog = SampleLog(directory: supportDirectory)
        let notifier = ThresholdNotifier(directory: supportDirectory)

        return UsageCoordinator(
            adapters: agents.adapters(),
            cache: cache,
            sampleLog: sampleLog,
            notifier: notifier,
            deliver: { notifications in
                await NotificationManager.deliver(notifications)
            },
            notificationPreferences: {
                NotificationPreferencesStore.load()
            }
        )
    }

    private static func makeResolver(defaults: UserDefaults) -> BinaryResolver {
        var overrides: [String: String] = [:]
        if let path = trimmedNonEmpty(defaults.string(forKey: DefaultsKey.claudeBinaryOverride)) {
            overrides["claude"] = path
        }
        if let path = trimmedNonEmpty(defaults.string(forKey: DefaultsKey.agyBinaryOverride)) {
            overrides["agy"] = path
        }
        overrides["codex"] = trimmedNonEmpty(defaults.string(forKey: DefaultsKey.codexBinaryOverride))
        overrides["opencode"] = trimmedNonEmpty(defaults.string(forKey: "opencodeBinaryOverride"))
        return BinaryResolver(overrides: overrides)
    }

    private static func trimmedNonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    nonisolated static func applicationSupportDirectory(fileManager: FileManager = .default) -> URL {
        let baseURL = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        let folderName = Bundle.main.bundleIdentifier ?? "Gauge"
        let directory = baseURL.appendingPathComponent(folderName, isDirectory: true)
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}

/// Presents banners and sound even while Gauge's popover or Settings window is focused.
private final class NotificationCenterDelegate: NSObject, UNUserNotificationCenterDelegate, Sendable {
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }
}

enum TestNotificationResult: Equatable, Sendable {
    case sent
    case denied
    case notAuthorized
    case unavailable
    case failed(String)
}

/// Requests authorization once, presents foreground banners, and delivers immediate
/// `UNNotificationRequest` items. Skips `UNUserNotificationCenter.current()` when running
/// outside a bundled app (no `bundleIdentifier`), avoiding an Objective-C exception during `swift run`.
enum NotificationManager {
    private static let delegate = NotificationCenterDelegate()

    private static var isSupported: Bool {
        Bundle.main.bundleIdentifier != nil
    }

    static func configureDelegate() {
        guard isSupported else { return }
        UNUserNotificationCenter.current().delegate = delegate
    }

    static func authorizationStatus() async -> UNAuthorizationStatus? {
        guard isSupported else { return nil }
        return await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    @MainActor
    static func requestAuthorizationIfNeeded(defaults: UserDefaults) async {
        guard isSupported else { return }
        guard !defaults.bool(forKey: DefaultsKey.hasRequestedNotificationAuth) else { return }
        _ = await requestAuthorization(defaults: defaults)
    }

    @MainActor
    static func requestAuthorization(defaults: UserDefaults = .standard) async -> UNAuthorizationStatus? {
        guard isSupported else { return nil }

        do {
            _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            defaults.set(true, forKey: DefaultsKey.hasRequestedNotificationAuth)
        } catch {
            // Leave the flag false so a transient failure retries on the next launch.
        }
        return await authorizationStatus()
    }

    static func sendTestNotification() async -> TestNotificationResult {
        guard isSupported else { return .unavailable }

        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            break
        case .denied:
            return .denied
        case .notDetermined:
            return .notAuthorized
        @unknown default:
            return .notAuthorized
        }

        let content = UNMutableNotificationContent()
        content.title = "Gauge Test Notification"
        content.body = "Notifications are working. You'll be alerted when usage gets low."
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: "gauge.test.\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        do {
            try await center.add(request)
            return .sent
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    static func openSystemSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    static func deliver(_ notifications: [PendingNotification]) async -> Set<NotificationKey> {
        guard !notifications.isEmpty, isSupported else { return [] }

        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized
            || settings.authorizationStatus == .provisional else {
            // Notifications denied or not yet granted — report none delivered so
            // UsageCoordinator retries on a subsequent refresh once authorized.
            return []
        }

        var delivered: Set<NotificationKey> = []
        for notification in notifications {
            let content = UNMutableNotificationContent()
            content.title = notification.title
            content.body = notification.body
            content.sound = .default

            let request = UNNotificationRequest(
                identifier: identifier(for: notification.key),
                content: content,
                trigger: nil
            )
            do {
                try await center.add(request)
                delivered.insert(notification.key)
            } catch {
                // Leave undelivered so a subsequent refresh can retry.
            }
        }
        return delivered
    }

    private static func identifier(for key: NotificationKey) -> String {
        let resetPart = key.resetsAt.map { String(Int($0.timeIntervalSince1970)) } ?? "none"
        return "\(key.providerID).\(key.bucketID).\(key.threshold).\(resetPart)"
    }
}

/// Manages `SMAppService.mainApp` registration backed by `DefaultsKey.launchAtLogin`.
@MainActor
enum LoginItemManager {
    static var isEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: DefaultsKey.launchAtLogin) != nil {
                return UserDefaults.standard.bool(forKey: DefaultsKey.launchAtLogin)
            }
            // Fall back to System Settings state when the user has not set a preference here.
            guard Bundle.main.bundleURL.pathExtension == "app" else { return false }
            let status = SMAppService.mainApp.status
            return status == .enabled || status == .requiresApproval
        }
        set { setEnabled(newValue, defaults: .standard) }
    }

    static func setEnabled(_ enabled: Bool, defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: DefaultsKey.launchAtLogin)
        sync(with: defaults)
    }

    static func sync(with defaults: UserDefaults = .standard) {
        // SMAppService.mainApp only applies inside a .app bundle.
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        // Only reconcile registration when the user has explicitly saved a preference,
        // so manual changes in System Settings are not silently undone at launch.
        guard defaults.object(forKey: DefaultsKey.launchAtLogin) != nil else { return }

        let desired = defaults.bool(forKey: DefaultsKey.launchAtLogin)
        let service = SMAppService.mainApp
        let status = service.status

        do {
            if desired {
                if status != .enabled && status != .requiresApproval {
                    try service.register()
                }
            } else {
                if status == .enabled || status == .requiresApproval {
                    try service.unregister()
                }
            }
        } catch {
            // Registration can fail on ad-hoc/unsigned builds or if overridden in
            // System Settings; do not crash app launch.
        }
    }
}
