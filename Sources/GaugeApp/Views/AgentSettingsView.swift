import AppKit
import GaugeCore
import SwiftUI
import UniformTypeIdentifiers

struct AgentSettingsView: View {
    @EnvironmentObject private var runtime: AppRuntime
    @State private var error: String?
    @State private var adding = false
    @State private var name = ""
    @State private var file: URL?
    @State private var lastScan: Date?
    @State private var draftIcon: NSImage?
    @State private var editingIcon: IconSelection?
    /// Bumped after an icon changes so cached logo views redraw.
    @State private var iconRevision = 0
    @State private var promptCopied = false
    @State private var showExample = false
    @FocusState private var nameFocused: Bool
    @State private var installedID: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if adding {
                customForm
            } else {
                HStack {
                    Text("Agents & harnesses").font(.title3.bold())
                    Spacer()
                    Button("Scan again") { runtime.rescan(); lastScan = .now }
                }
                Text("Gauge checks for supported tools and local history automatically. Turn off an agent to stop tracking it.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                VStack(spacing: 10) {
                    ForEach(AgentDiscovery.commands.keys.sorted(), id: \.self) { id in
                        row(id, file: runtime.discovery.binaries[id], custom: nil)
                        Divider()
                    }
                    ForEach(runtime.discovery.local) { agent in
                        row(agent.id, file: agent.file, custom: agent)
                        Divider()
                    }
                }.padding(.vertical, 3)
                Spacer(minLength: 0)
                HStack {
                    Button("Add custom harness…") { adding = true }
                    Spacer()
                    if let lastScan {
                        Text("Scanned \(lastScan.formatted(date: .omitted, time: .standard))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(18)
        .sheet(item: $editingIcon) { selection in
            IconEditor(original: selection.image) { image in
                if let name = selection.existingName {
                    setIcon(image, for: name)
                } else {
                    draftIcon = image
                }
            }
        }
        .onAppear { runtime.rescan(); takeDraft() }
        .onChange(of: runtime.draftHarnessName) { takeDraft() }
        .alert("Couldn’t add agent", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
    }

    private func row(_ id: String, file: URL?, custom: LocalAgent?) -> some View {
        let found = runtime.discovery.detected.contains(id)
        let capabilities = HarnessCapabilities.of(id, local: runtime.discovery.local)
        // Built-in plan limits need the CLI itself, not just its history.
        let label = custom != nil || file != nil || !capabilities.planLimits
            ? capabilities.summary
            : capabilities.summary.replacingOccurrences(of: "Plan limits", with: "Plan limits need the CLI")
        let enabled = Binding(get: { found && !runtime.discovery.disabled.contains(id) },
                              set: { runtime.setEnabled($0, id: id) })
        return HStack(spacing: 10) {
            ProviderGauge(providerID: id, remaining: found ? 1 : 0, size: 22)
                .id(iconRevision)
            VStack(alignment: .leading, spacing: 2) {
                Text(ProviderDisplay.displayName(for: id)).font(.headline).lineLimit(1)
                Text(found ? label : "Not detected")
                    .foregroundStyle(.secondary).font(.caption)
            }
            Spacer()
            if let custom {
                Menu {
                    Button("Change icon…") { pickImage(for: custom.name) }
                    if FileManager.default.fileExists(atPath: AgentLogo.customIconURL(for: custom.name).path) {
                        Button("Edit current icon…") {
                            editImage(AgentLogo.customIconURL(for: custom.name), for: custom.name)
                        }
                    }
                    Button("Use default icon") {
                        AgentLogo.removeCustomIcon(for: custom.name)
                        iconRevision += 1
                    }
                    Button("Show usage file in Finder") { NSWorkspace.shared.activateFileViewerSelecting([custom.file]) }
                    Divider()
                    Button("Remove harness", role: .destructive) {
                        AgentLogo.removeCustomIcon(for: custom.name)
                        runtime.remove(custom)
                    }
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).fixedSize()
                .accessibilityLabel("Configure \(custom.name)")
            } else if id != "opencode" {
                Menu {
                    Button("Choose executable…") { chooseExecutable(id) }
                    Button("Use automatic path") { runtime.setExecutable(nil, for: id) }
                    if let file {
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                    }
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).fixedSize()
                .accessibilityLabel("Configure \(ProviderDisplay.displayName(for: id))")
            }
            Toggle(ProviderDisplay.displayName(for: id), isOn: enabled)
                .labelsHidden().toggleStyle(.switch).controlSize(.small).disabled(!found)
        }
    }

    private func chooseExecutable(_ id: String) {
        let panel = NSOpenPanel()
        panel.title = "Choose the \(AgentDiscovery.commands[id] ?? id) executable"
        panel.showsHiddenFiles = true
        panel.prompt = "Connect"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard FileManager.default.isExecutableFile(atPath: url.path),
              url.lastPathComponent == AgentDiscovery.commands[id] else {
            error = "Choose the executable named \(AgentDiscovery.commands[id] ?? id)."
            return
        }
        runtime.setExecutable(url, for: id)
    }

    private var customForm: some View {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let agent = CatalogAgent.match(title)
        let slug = agent?.id ?? title.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: "-")
        let path = "~/.gauge/\(slug.isEmpty ? "harness" : slug)-activity.json"
        let target = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        let prompt = setupPrompt(agent?.name ?? (title.isEmpty ? "this CLI or harness" : title), path: path)
        let content = showExample ? Self.example : prompt
        return VStack(alignment: .leading, spacing: 12) {
            Text("Add custom harness").font(.title3.bold())
            HStack(spacing: 10) {
                Button { pickImage() } label: {
                    Group {
                        if let image = draftIcon {
                            Image(nsImage: image).resizable().scaledToFill()
                                .frame(width: 32, height: 32).clipShape(RoundedRectangle(cornerRadius: 7))
                        } else {
                            // Preview of what the harness will show without a chosen icon.
                            ProviderGauge(providerID: agent?.id ?? "local:" + title, remaining: 1, size: 32)
                        }
                    }
                }
                .buttonStyle(.plain)
                .help("Choose an icon (optional)")
                .accessibilityLabel("Choose icon")
                TextField("Agent or harness name", text: $name)
                    .focused($nameFocused)
                    .onAppear { nameFocused = title.isEmpty }
            }
            if let agent {
                HStack {
                    Label("Recognized as \(agent.name)", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Color.accentColor)
                    if installedID == agent.id { Text("Installed").foregroundStyle(.secondary) }
                }.font(.caption.weight(.medium))
                .task(id: agent.id) {
                    let installed = await Task.detached { (try? BinaryResolver().resolve(agent.command)) != nil }.value
                    if !Task.isCancelled { installedID = installed ? agent.id : nil }
                }
            }
            Text("Click the icon to choose an image (PNG, JPEG, SVG, WebP, HEIC, GIF or TIFF). Gauge matches known names to their logos and uses colored initials for other names.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            HStack {
                Picker("Instructions", selection: $showExample) {
                    Text("Setup prompt").tag(false)
                    Text("Example JSON").tag(true)
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    promptCopied = NSPasteboard.general.setString(content, forType: .string)
                } label: {
                    Label(promptCopied ? "Copied" : showExample ? "Copy JSON" : "Copy prompt",
                          systemImage: promptCopied ? "checkmark" : "doc.on.doc")
                }.controlSize(.small)
                .disabled(!showExample && title.isEmpty)
            }
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Image(systemName: title.isEmpty ? "arrow.up.circle.fill" : "info.circle.fill")
                    .foregroundStyle(Color.accentColor).accessibilityHidden(true)
                if showExample {
                    Text("Include **limits**, **activity** or both. Use real values from your tool.")
                } else if title.isEmpty {
                    Text("**Enter a name above** to enable **Copy prompt**.")
                } else if file != nil {
                    Text("**Add** connects the selected file. Choose **Use default** to use the path in the prompt.")
                } else {
                    Text("Paste the prompt into **\(agent?.command ?? "your agent’s chat")**. Click **Add** once the file exists.")
                }
            }
            .font(.callout).fixedSize(horizontal: false, vertical: true)
            .padding(9).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 7))
            ScrollView {
                Text(verbatim: content)
                    .font(showExample ? .system(.caption, design: .monospaced) : .callout)
                    .lineSpacing(2).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(12)
            }
            .background(.background, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(.quaternary))
            .id(content)
            .onChange(of: content) { promptCopied = false }
            HStack {
                Label("Usage file", systemImage: "doc.text").font(.callout.weight(.semibold))
                Spacer()
                if file != nil {
                    Button("Use default") { file = nil }.controlSize(.small)
                }
                Button("Browse…") {
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [.json]
                    panel.showsHiddenFiles = true
                    let directory = (file ?? target).deletingLastPathComponent()
                    if FileManager.default.fileExists(atPath: directory.path) { panel.directoryURL = directory }
                    if panel.runModal() == .OK { file = panel.url }
                }.controlSize(.small)
            }
            Text(verbatim: file?.path ?? path).font(.system(.callout, design: .monospaced))
                .lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(file?.path ?? path)
            Divider()
            HStack {
                Text("Gauge reads this file on refresh.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { resetForm() }.keyboardShortcut(.cancelAction)
                Button("Add") {
                    let source = file ?? target
                    guard FileManager.default.fileExists(atPath: source.path) else {
                        error = "No file at \(file?.path ?? path). Run the setup prompt or browse for an existing JSON file."
                        return
                    }
                    do {
                        let agent = try LocalAgent(name: title, file: source)
                        try runtime.add(agent)
                        if let draftIcon { setIcon(draftIcon, for: agent.name) }
                        resetForm()
                    } catch CocoaError.fileWriteFileExists {
                        error = "This name or file is already connected."
                    } catch let problem { error = problem.localizedDescription }
                }.keyboardShortcut(.defaultAction).disabled(title.isEmpty)
            }
        }
    }

    private func resetForm() {
        name = ""; file = nil; draftIcon = nil; promptCopied = false; showExample = false; adding = false
    }

    private func pickImage(for name: String? = nil) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.prompt = "Preview"
        if panel.runModal() == .OK, let url = panel.url { editImage(url, for: name) }
    }

    private func editImage(_ url: URL, for name: String?) {
        guard let image = NSImage(contentsOf: url), image.isValid, image.size.width > 0, image.size.height > 0 else {
            error = "That image couldn’t be opened."
            return
        }
        editingIcon = IconSelection(image: image, existingName: name)
    }

    private func setIcon(_ image: NSImage, for name: String) {
        do {
            try AgentLogo.saveCustomIcon(image, for: name)
            iconRevision += 1
        } catch {
            self.error = "That image couldn’t be used as an icon."
        }
    }

    private func takeDraft() {
        guard let draft = runtime.draftHarnessName else { return }
        resetForm()
        name = draft
        file = nil
        adding = true
        runtime.draftHarnessName = nil
    }

    private func setupPrompt(_ tool: String, path: String) -> String {
        """
        Connect \(tool) to Gauge on macOS. Use the CLI or harness’s local usage records to write:
        \(path)

        Keep the exporter in ~/.gauge. Atomically replace the file with the last seven local calendar days (under 5 MB). Example:
        {"activity":[{"timestamp":"2026-12-19T16:20:00Z","provider":"openai","model":"gpt-5","inputTokens":120,"outputTokens":30,"reasoningTokens":10,"cacheReadTokens":500,"cacheWriteTokens":20}]}

        Count each request once. Use UTC timestamps to whole seconds and separate cache and reasoning from input/output. Omit unknown fields or use "count" for total-only records. Never guess tokens or plan limits.

        Read locally without modifying logs. Export only usage metadata. If no reliable source exists, explain why and stop. Otherwise verify the file, give me the refresh command and ask before scheduling updates.
        """
    }

    private static let example = """
    {
      "limits": [
        {"label":"Session","remainingPercent":75,"resetsAt":"\(Date.now.addingTimeInterval(7200).ISO8601Format())"}
      ],
      "activity": [
        {"timestamp":"\(Date.now.ISO8601Format())","provider":"anthropic","model":"claude-sonnet",
         "inputTokens":1200,"outputTokens":340,"cacheReadTokens":5000}
      ]
    }
    """
}
