import AppKit
import GaugeCore
import SwiftUI

/// Replaces the panel content (like Omarchy's agents "+" page): one screen, no scrolling.
struct AddAgentView: View {
    @ObservedObject var runtime: AppRuntime
    let onConnectFile: (String) -> Void
    let onDone: () -> Void
    @State private var selected: CatalogAgent?
    @State private var installed: Set<String> = []
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button(action: onDone) { Label("Back", systemImage: "chevron.left") }
                    .buttonStyle(.borderless)
                Spacer()
                Text("Add an agent").font(.subheadline.weight(.semibold))
                Spacer()
                Color.clear.frame(width: 44, height: 1)
            }

            section("Tracked automatically", "Plan limits come from each CLI; activity from its local history.")
            HStack(spacing: 6) {
                ForEach(CatalogAgent.builtIns) { agent in tile(agent) }
            }

            section("Other agents", "Connect a CLI or harness with a local usage file.")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                ForEach(CatalogAgent.featured) { agent in chip(agent) }
            }

            if let selected { detail(selected) } else { howItWorks }

            Button {
                onConnectFile("")
            } label: {
                Label("Add custom agent or harness…", systemImage: "plus.circle")
                    .font(.callout.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.25)))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .onAppear {
            runtime.rescan()
            let resolver = BinaryResolver()
            installed = Set(CatalogAgent.featured.compactMap { (try? resolver.resolve($0.command)) != nil ? $0.id : nil })
        }
    }

    // MARK: - Pieces

    private func section(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.caption.weight(.semibold))
            Text(subtitle).font(.caption2).foregroundStyle(.secondary)
        }
    }

    private enum Status { case tracking, off, notFound }

    private func status(_ agent: CatalogAgent) -> Status {
        guard runtime.discovery.detected.contains(agent.id) else { return .notFound }
        return runtime.discovery.disabled.contains(agent.id) ? .off : .tracking
    }

    private func tile(_ agent: CatalogAgent) -> some View {
        let state = status(agent)
        return Button { select(agent) } label: {
            VStack(spacing: 4) {
                mark(agent.id).frame(width: 26, height: 26)
                    .opacity(state == .tracking ? 1 : 0.45)
                Text(agent.name).font(.caption2.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
                badge(state)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 7)
            .background(selected == agent ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05),
                        in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(agent.name), \(label(for: state))")
    }

    private func chip(_ agent: CatalogAgent) -> some View {
        let found = installed.contains(agent.id)
        let connected = runtime.discovery.local.contains { CatalogAgent.match($0.name)?.id == agent.id }
        return Button { select(agent) } label: {
            HStack(spacing: 6) {
                ProviderGauge(providerID: agent.id, remaining: 1, size: 15)
                Text(agent.name).font(.caption).lineLimit(1)
                Spacer(minLength: 0)
                Circle().fill(connected ? Color.green : found ? Color.orange : Color.secondary.opacity(0.35))
                    .frame(width: 6, height: 6)
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(selected == agent ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05),
                        in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(agent.name), \(connected ? "connected" : found ? "installed" : "not installed")")
    }

    private func mark(_ id: String) -> some View {
        ProviderGauge(providerID: id, remaining: 1, size: 26)
    }

    private func label(for state: Status) -> String {
        switch state {
        case .tracking: "Tracking"
        case .off: "Off"
        case .notFound: "Not found"
        }
    }

    private func badge(_ state: Status) -> some View {
        Text(label(for: state))
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(state == .tracking ? Color.green : .secondary)
    }

    private func select(_ agent: CatalogAgent) {
        copied = false
        selected = selected == agent ? nil : agent
    }

    // MARK: - Detail card

    @ViewBuilder
    private func detail(_ agent: CatalogAgent) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(agent.name).font(.callout.weight(.semibold))
            if agent.builtIn {
                switch status(agent) {
                case .tracking:
                    Text(agent.id == "opencode"
                         ? "Connected. Its activity appears in the Activity tab."
                         : "Connected. Limits appear in the Limits tab, activity in Activity.")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Stop tracking") { runtime.setEnabled(false, id: agent.id) }.controlSize(.small)
                case .off:
                    Text("Found on this Mac but switched off.").font(.caption).foregroundStyle(.secondary)
                    Button("Start tracking") { runtime.setEnabled(true, id: agent.id) }.controlSize(.small)
                case .notFound:
                    Text("1. Install it in Terminal:  2. Sign in by running `\(agent.command)` once.  3. Click ↻ — Gauge adds it automatically.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if let install = agent.install { command(install) }
                }
            } else {
                Text("Open Settings for a setup prompt to paste into \(agent.command), or connect an existing JSON file.")
                     .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Connect usage file…") { onConnectFile(agent.name) }.controlSize(.small)
                    Button("Website") { open(agent.website) }.controlSize(.small)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
    }

    private func command(_ text: String) -> some View {
        HStack(spacing: 6) {
            Text(text).font(.system(size: 10, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                .textSelection(.enabled)
            Spacer(minLength: 0)
            Button(copied ? "Copied" : "Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                copied = true
            }.controlSize(.small)
        }
    }

    private var howItWorks: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("How adding works").font(.caption.weight(.semibold))
            Text("• Gauge tracks the top four tools automatically when detected.")
            Text("• Select an agent for setup steps, or to switch it off.")
            Text("• Green dot: connected · Orange: installed, not yet connected.")
        }
        .font(.caption2).foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func open(_ string: String) {
        if let url = URL(string: string) { NSWorkspace.shared.open(url) }
    }
}
