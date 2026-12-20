import AppKit
import GaugeCore
import SwiftUI

/// Main 300pt popover panel displaying all providers in stable sorted order,
/// with a refresh header and status/action footer.
struct PanelView: View {
    @ObservedObject private var coordinator: UsageCoordinator
    @ObservedObject private var runtime: AppRuntime
    private let onAdd: () -> Void
    private let onConnectFile: (String) -> Void
    private let onOpenSettings: (() -> Void)?
    private let onQuit: () -> Void

    @State private var isRefreshing = false

    init(
        coordinator: UsageCoordinator,
        runtime: AppRuntime,
        onAdd: @escaping () -> Void,
        onConnectFile: @escaping (String) -> Void,
        onOpenSettings: (() -> Void)? = nil,
        onQuit: @escaping () -> Void = { NSApplication.shared.terminate(nil) }
    ) {
        self.coordinator = coordinator
        self.runtime = runtime
        self.onAdd = onAdd
        self.onConnectFile = onConnectFile
        self.onOpenSettings = onOpenSettings
        self.onQuit = onQuit
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            PanelContentView(
                runtime: runtime,
                onConnectFile: onConnectFile,
                states: coordinator.states,
                lastRefresh: coordinator.lastRefresh,
                isRefreshing: isRefreshing,
                now: context.date,
                discovery: runtime.discovery,
                onAdd: onAdd,
                onRescan: runtime.rescan,
                onRefresh: {
                    isRefreshing = true
                    defer { isRefreshing = false }
                    await coordinator.refresh()
                },
                onOpenSettings: onOpenSettings,
                onQuit: onQuit
            )
        }
    }
}

/// Pure presentation view backing `PanelView` so `#Preview` blocks can render
/// static mock states without instantiating a live `UsageCoordinator`.
struct PanelContentView: View {
    @State private var showTokens = false
    @State private var tokenRefresh = 0
    @State private var showAdd = false
    var runtime: AppRuntime? = nil
    var onConnectFile: (String) -> Void = { _ in }
    let states: [String: ProviderState]
    let lastRefresh: Date?
    var isRefreshing: Bool = false
    var now: Date = .now
    var discovery: AgentDiscovery?
    var onAdd: () -> Void = {}
    var onRescan: () -> Void = {}
    var onRefresh: () async -> Void = {}
    var onOpenSettings: (() -> Void)? = nil
    var onQuit: () -> Void = { NSApplication.shared.terminate(nil) }

    @State private var quickSettings = QuickSettingsAnchor()

    private var sortedProviders: [(id: String, state: ProviderState)] {
        states.keys.sorted().compactMap { key in
            guard let state = states[key] else { return nil }
            return (id: key, state: state)
        }
    }

    private var updatedLabel: String {
        guard let lastRefresh else {
            return "Not updated yet"
        }
        return "Updated \(RelativeAgeFormatter.ago(from: lastRefresh, now: now))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header

            if showAdd, let runtime {
                AddAgentView(runtime: runtime, onConnectFile: onConnectFile, onDone: { showAdd = false })
            } else {
                content
            }

            Divider()

            footer
        }
        .padding(12)
        .frame(width: 300)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    @ViewBuilder
    private var content: some View {
            Picker("View", selection: $showTokens) {
                Text("Limits").tag(false)
                Text("Activity").tag(true)
            }
            .labelsHidden()
            .pickerStyle(.segmented)

            if showTokens, let discovery {
                if discovery.tokenIDs.isEmpty {
                    Text("Use + to connect an agent with local activity.").font(.callout)
                } else {
                    TokenUsageView(refresh: tokenRefresh, now: now, discovery: discovery)
                        .id(discovery)
                }
            } else if sortedProviders.isEmpty {
                Text(discovery?.limitIDs.isEmpty == true ? "No limits enabled. Use + to manage agents." : "Checking limits…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 12)
            } else {
                limits
            }
    }

    private var limits: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(sortedProviders.enumerated()), id: \.element.id) { index, entry in
                if index > 0 { Divider() }
                ProviderSection(providerID: entry.id, state: entry.state, now: now)
            }
        }
    }

    private var header: some View {
        HStack {
            Text("Gauge")
                .font(.headline)

            Spacer()

            Button {
                showAdd.toggle()
                onAdd()
            } label: {
                Image(systemName: showAdd ? "xmark" : "plus")
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Add agent or harness")

            Button {
                onRescan()
                if showTokens && !showAdd {
                    tokenRefresh += 1
                    return
                }
                Task {
                    await onRefresh()
                }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.borderless)
            .disabled(isRefreshing)
            .help("Refresh usage")
            .accessibilityLabel("Refresh")
        }
    }

    private var footer: some View {
        HStack(spacing: 4) {
            Text(showAdd ? "\(discovery?.detected.count ?? 0) agents found" : showTokens ? "Local activity · This Mac" : updatedLabel)
                .font(.caption2)
                .foregroundStyle(.tertiary)

            Spacer()

            Button {
                quickSettings.dismiss()
                onOpenSettings?()
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 10))
                    Text("Settings")
                }
                .padding(.horizontal, 3)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .keyboardShortcut(",", modifiers: .command)
            .accessibilityHint("Open the full settings window")
            .background {
                if let runtime {
                    QuickSettingsHost(anchor: quickSettings, settings: runtime.generalSettings)
                }
            }

            Text("·")
                .font(.caption2)
                .foregroundStyle(.tertiary)

            Button("Quit") {
                onQuit()
            }
            .buttonStyle(.borderless)
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .onDisappear { quickSettings.dismiss() }
    }
}

private struct QuickSettingsHost: NSViewRepresentable {
    let anchor: QuickSettingsAnchor
    let settings: GeneralSettings

    func makeNSView(context: Context) -> QuickSettingsAnchor { anchor }
    func updateNSView(_ view: QuickSettingsAnchor, context: Context) { view.settings = settings }
    static func dismantleNSView(_ view: QuickSettingsAnchor, coordinator: ()) { view.dismiss() }
}

/// An application-defined popover leaves the underlying Settings button clickable
/// even when the pointer has already lingered long enough to show quick settings.
private final class QuickSettingsAnchor: NSView {
    weak var settings: GeneralSettings?
    private let popover = NSPopover()
    private var pending: Task<Void, Never>?
    private var pointerArea: NSTrackingArea?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let pointerArea { removeTrackingArea(pointerArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        pointerArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        guard !popover.isShown, NSEvent.pressedMouseButtons == 0 else { return }
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self, let settings, window?.isVisible == true,
                  containsPointer, NSEvent.pressedMouseButtons == 0 else { return }
            popover.behavior = .applicationDefined
            popover.animates = false
            popover.contentViewController = NSHostingController(
                rootView: GeneralSettingsView(settings: settings, compact: true)
            )
            popover.show(relativeTo: bounds, of: self, preferredEdge: .minY)
            // Crossing the window boundary can lose exit events. Check both
            // surfaces while visible and allow time to cross the arrow gap.
            var lastInside = ContinuousClock.now
            while !Task.isCancelled, popover.isShown {
                guard window?.isVisible == true else { break }
                let panel = popover.contentViewController?.view.window
                if containsPointer || panel?.frame.insetBy(dx: -4, dy: -4).contains(NSEvent.mouseLocation) == true {
                    lastInside = .now
                } else if lastInside.duration(to: .now) >= .milliseconds(250) {
                    break
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
            if !Task.isCancelled { dismiss() }
        }
    }

    override func mouseExited(with event: NSEvent) {
        if !popover.isShown { pending?.cancel() }
    }

    private var containsPointer: Bool {
        guard let window else { return false }
        return bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }

    func dismiss() {
        pending?.cancel()
        pending = nil
        popover.close()
        popover.contentViewController = nil
    }
}

private enum PanelPreviewFixtures {
    static func normal(now: Date) -> [String: ProviderState] {
        [
            "codex": .ok(ProviderUsage(
                providerID: "codex",
                groups: [BucketGroup(name: nil, buckets: [
                    Bucket(id: "primary", label: "5 hours", remainingFraction: 0.72, resetsAt: now.addingTimeInterval(7200)),
                    Bucket(id: "secondary", label: "Weekly", remainingFraction: 0.43, resetsAt: now.addingTimeInterval(259200)),
                ])],
                fetchedAt: now
            )),
            "claude": .ok(ProviderUsage(
                providerID: "claude",
                groups: [
                    BucketGroup(name: nil, buckets: [
                        Bucket(id: "session", label: "Session", remainingFraction: 0.57, resetsAt: now.addingTimeInterval(2 * 3600 + 20 * 60)),
                        Bucket(id: "week", label: "This week", remainingFraction: 0.86, resetsAt: now.addingTimeInterval(6 * 86400)),
                    ])
                ],
                fetchedAt: now
            )),
            "antigravity": .ok(ProviderUsage(
                providerID: "antigravity",
                groups: [
                    BucketGroup(name: "Gemini Models", buckets: [
                        Bucket(id: "5h", label: "5 hours", remainingFraction: 0.60, resetsAt: now.addingTimeInterval(3 * 3600 + 10 * 60)),
                        Bucket(id: "weekly", label: "This week", remainingFraction: 0.90, resetsAt: now.addingTimeInterval(5 * 86400)),
                    ])
                ],
                fetchedAt: now
            )),
        ]
    }

    static func low(now: Date) -> [String: ProviderState] {
        [
            "claude": .ok(ProviderUsage(
                providerID: "claude",
                groups: [
                    BucketGroup(name: nil, buckets: [
                        Bucket(id: "session", label: "Session", remainingFraction: 0.22, resetsAt: now.addingTimeInterval(95 * 60)),
                        Bucket(id: "week", label: "This week", remainingFraction: 0.08, resetsAt: now.addingTimeInterval(2 * 86400)),
                    ])
                ],
                fetchedAt: now
            )),
            "antigravity": .ok(ProviderUsage(
                providerID: "antigravity",
                groups: [
                    BucketGroup(name: "Gemini Models", buckets: [
                        Bucket(id: "5h", label: "5 hours", remainingFraction: 0.09, resetsAt: now.addingTimeInterval(41 * 60)),
                        Bucket(id: "weekly", label: "This week", remainingFraction: 0.24, resetsAt: now.addingTimeInterval(4 * 86400)),
                    ])
                ],
                fetchedAt: now
            )),
        ]
    }

    static func failed(now: Date) -> [String: ProviderState] {
        [
            "claude": .ok(ProviderUsage(
                providerID: "claude",
                groups: [
                    BucketGroup(name: nil, buckets: [
                        Bucket(id: "session", label: "Session", remainingFraction: 0.57, resetsAt: now.addingTimeInterval(2 * 3600 + 20 * 60)),
                        Bucket(id: "week", label: "This week", remainingFraction: 0.86, resetsAt: now.addingTimeInterval(6 * 86400)),
                    ])
                ],
                fetchedAt: now
            )),
            "antigravity": .failed(
                message: "agy exited with status 1",
                lastGood: ProviderUsage(
                    providerID: "antigravity",
                    groups: [
                        BucketGroup(name: "Gemini Models", buckets: [
                            Bucket(id: "5h", label: "5 hours", remainingFraction: 0.60, resetsAt: now.addingTimeInterval(3 * 3600)),
                            Bucket(id: "weekly", label: "This week", remainingFraction: 0.90, resetsAt: now.addingTimeInterval(5 * 86400)),
                        ])
                    ],
                    fetchedAt: now.addingTimeInterval(-22 * 60)
                )
            ),
        ]
    }
}

#Preview("PanelView · Normal · Light") {
    let now = Date()
    PanelContentView(
        states: PanelPreviewFixtures.normal(now: now),
        lastRefresh: now.addingTimeInterval(-2 * 60),
        now: now
    )
    .preferredColorScheme(.light)
}

#Preview("PanelView · Normal · Dark") {
    let now = Date()
    PanelContentView(
        states: PanelPreviewFixtures.normal(now: now),
        lastRefresh: now.addingTimeInterval(-2 * 60),
        now: now
    )
    .preferredColorScheme(.dark)
}

#Preview("PanelView · Low · Light") {
    let now = Date()
    PanelContentView(
        states: PanelPreviewFixtures.low(now: now),
        lastRefresh: now.addingTimeInterval(-4 * 60),
        now: now
    )
    .preferredColorScheme(.light)
}

#Preview("PanelView · Low · Dark") {
    let now = Date()
    PanelContentView(
        states: PanelPreviewFixtures.low(now: now),
        lastRefresh: now.addingTimeInterval(-4 * 60),
        now: now
    )
    .preferredColorScheme(.dark)
}

#Preview("PanelView · Failed · Light") {
    let now = Date()
    PanelContentView(
        states: PanelPreviewFixtures.failed(now: now),
        lastRefresh: now.addingTimeInterval(-22 * 60),
        now: now
    )
    .preferredColorScheme(.light)
}

#Preview("PanelView · Failed · Dark") {
    let now = Date()
    PanelContentView(
        states: PanelPreviewFixtures.failed(now: now),
        lastRefresh: now.addingTimeInterval(-22 * 60),
        now: now
    )
    .preferredColorScheme(.dark)
}
