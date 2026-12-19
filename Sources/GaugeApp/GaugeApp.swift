import AppKit
import Foundation
import GaugeCore
import ServiceManagement
import SwiftUI
import UserNotifications

enum DefaultsKey {
    static let claudeBinaryOverride = "claudeBinaryOverride"
    static let agyBinaryOverride = "agyBinaryOverride"
    static let hasRequestedNotificationAuth = "hasRequestedNotificationAuth"
    static let launchAtLogin = "launchAtLogin"
}

@main
struct GaugeApp: App {
    @StateObject private var runtime = AppRuntime()

    var body: some Scene {
        MenuBarExtra {
            PanelContainerView(coordinator: runtime.coordinator)
        } label: {
            MenuBarLabelView(coordinator: runtime.coordinator)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
        }
    }
}

/// Observes `UsageCoordinator` directly so `MenuBarLabel` re-renders whenever
/// `coordinator.states` changes (SwiftUI does not cascade nested `ObservableObject` updates).
private struct MenuBarLabelView: View {
    @ObservedObject var coordinator: UsageCoordinator

    var body: some View {
        MenuBarLabel(states: coordinator.states)
    }
}

/// Wraps `PanelView` with panel-open staleness refresh and Settings window activation.
private struct PanelContainerView: View {
    @ObservedObject var coordinator: UsageCoordinator
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        PanelView(
            coordinator: coordinator,
            onOpenSettings: {
                NSApp.activate()
                openSettings()
            }
        )
        .background(
            WindowKeyObserver {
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

    private let defaults: UserDefaults
    private var hasStarted = false
    nonisolated(unsafe) private var launchObserver: NSObjectProtocol?
    nonisolated(unsafe) private var wakeObserver: NSObjectProtocol?
    nonisolated(unsafe) private var pollTask: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.coordinator = Self.makeCoordinator(defaults: defaults)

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
                await self.coordinator.refresh()
            }
        }
    }

    private static func makeCoordinator(defaults: UserDefaults) -> UsageCoordinator {
        let resolver = makeResolver(defaults: defaults)
        let runner = ProcessRunner()

        let adapters: [UsageAdapter] = [
            makeClaudeAdapter(resolver: resolver, runner: runner),
            makeAntigravityAdapter(resolver: resolver, runner: runner),
        ]

        let supportDirectory = applicationSupportDirectory()
        let cache = UsageCache(directory: supportDirectory)
        let sampleLog = SampleLog(directory: supportDirectory)
        let notifier = ThresholdNotifier(directory: supportDirectory)

        return UsageCoordinator(
            adapters: adapters,
            cache: cache,
            sampleLog: sampleLog,
            notifier: notifier,
            deliver: { notifications in
                await NotificationManager.deliver(notifications)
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
        return BinaryResolver(overrides: overrides)
    }

    private static func trimmedNonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private static func makeClaudeAdapter(resolver: BinaryResolver, runner: ProcessRunner) -> UsageAdapter {
        do {
            let executable = try resolver.resolve("claude")
            return ClaudeAdapter(runner: runner, executable: executable)
        } catch {
            return UnavailableAdapter(
                providerID: "claude",
                displayName: "Claude Code",
                message: "claude binary not found"
            )
        }
    }

    private static func makeAntigravityAdapter(resolver: BinaryResolver, runner: ProcessRunner) -> UsageAdapter {
        do {
            let executable = try resolver.resolve("agy")
            return AntigravityAdapter(runner: runner, executable: executable)
        } catch {
            return UnavailableAdapter(
                providerID: "antigravity",
                displayName: "Antigravity",
                message: "agy binary not found"
            )
        }
    }

    private static func applicationSupportDirectory(fileManager: FileManager = .default) -> URL {
        let baseURL = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        let folderName = Bundle.main.bundleIdentifier ?? "Gauge"
        let directory = baseURL.appendingPathComponent(folderName, isDirectory: true)
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}

/// Placeholder adapter used when a provider's CLI binary cannot be resolved at launch,
/// so the app starts cleanly and surfaces `.failed` (with any cached last-good) on refresh.
private struct UnavailableAdapter: UsageAdapter {
    let providerID: String
    let displayName: String
    let message: String

    func fetch() async throws -> ProviderUsage {
        throw AdapterError.binaryUnavailable(message)
    }
}

/// Requests authorization once and delivers immediate `UNNotificationRequest` items.
/// Skips `UNUserNotificationCenter.current()` when running outside a bundled app
/// (no `bundleIdentifier`), avoiding an Objective-C exception during `swift run`.
enum NotificationManager {
    private static var isSupported: Bool {
        Bundle.main.bundleIdentifier != nil
    }

    static func authorizationStatus() async -> UNAuthorizationStatus? {
        guard isSupported else { return nil }
        return await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    @MainActor
    static func requestAuthorizationIfNeeded(defaults: UserDefaults) async {
        guard isSupported else { return }
        guard !defaults.bool(forKey: DefaultsKey.hasRequestedNotificationAuth) else { return }

        do {
            _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            defaults.set(true, forKey: DefaultsKey.hasRequestedNotificationAuth)
        } catch {
            // Leave the flag false so a transient failure retries on the next launch.
        }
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
