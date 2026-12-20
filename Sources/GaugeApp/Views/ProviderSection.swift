import GaugeCore
import SwiftUI

enum ProviderDisplay {
    static func displayName(for providerID: String) -> String {
        if providerID.hasPrefix("local:") { return String(providerID.dropFirst(6)) }
        return switch providerID {
        case "claude":
            "Claude Code"
        case "codex":
            "Codex"
        case "opencode":
            "OpenCode"
        case "antigravity":
            "Antigravity"
        default:
            providerID.capitalized
        }
    }
}

enum RelativeAgeFormatter {
    /// Formats a past elapsed interval such as `"just now"`, `"22m ago"`, `"2h ago"`, or `"3d ago"`.
    static func ago(from date: Date, now: Date) -> String {
        let elapsed = max(0, now.timeIntervalSince(date))
        let totalMinutes = Int(elapsed / 60)

        if totalMinutes < 1 {
            return "just now"
        }
        if totalMinutes < 60 {
            return "\(totalMinutes)m ago"
        }
        let hours = totalMinutes / 60
        if hours < 24 {
            return "\(hours)h ago"
        }
        let days = hours / 24
        return "\(days)d ago"
    }
}

/// A clockwise sweep replaces the consumed part of the logo with gray.
struct ProviderGauge: View {
    let providerID: String
    let remaining: Double?
    let size: CGFloat

    var body: some View {
        let fraction = min(1, max(0, remaining ?? 0))
        Group {
            if let logo = AgentLogo.resolve(providerID) {
                let image = Image(nsImage: logo.image)
                ZStack {
                    if fraction < 1 {
                        if logo.opaque {
                            // A square app icon would gray into a flat block; desaturate it instead.
                            image.resizable().grayscale(1).opacity(0.5)
                        } else {
                            image.renderingMode(.template).resizable()
                                .foregroundStyle(Color.gray.opacity(0.72))
                        }
                    }
                    if fraction > 0 {
                        image.renderingMode(logo.template ? .template : .original)
                            .resizable()
                            .foregroundStyle(Theme.codex)
                            .mask { sweep(fraction) }
                    }
                }
                .aspectRatio(logo.image.size.width / logo.image.size.height, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: logo.opaque ? size * 0.22 : 0))
                .frame(width: size * logo.scale, height: size * logo.scale)
            } else {
                // Agents without a logo get a monogram that depletes the same way.
                let mark = Monogram(name: ProviderDisplay.displayName(for: providerID), size: size)
                ZStack {
                    if fraction < 1 { mark.grayscale(1).opacity(0.5) }
                    if fraction > 0 { mark.mask { sweep(fraction) } }
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func sweep(_ fraction: Double) -> some View {
        if fraction == 1 { Rectangle() } else { RemainingSector(fraction: fraction) }
    }
}

/// Bundled brand marks, plus icons the user picks for custom harnesses.
struct AgentLogo {
    let image: NSImage
    /// Monochrome marks follow light/dark mode instead of using their own colors.
    var template = false
    /// Square app icons with a filled background.
    var opaque = false
    /// Compensates for each asset's transparent padding so marks look equally large.
    var scale: CGFloat = 1

    private static func bundled(_ name: String, template: Bool = false, opaque: Bool = false, scale: CGFloat = 1) -> AgentLogo? {
        let url = Bundle.main.url(forResource: name, withExtension: "png")
            ?? Bundle.module.url(forResource: name, withExtension: "png")
        return url.flatMap(NSImage.init(contentsOf:)).map {
            AgentLogo(image: $0, template: template, opaque: opaque, scale: scale)
        }
    }

    private static let builtIn: [String: AgentLogo] = [
        "codex": bundled("OpenAIBlossom", template: true, scale: 2),
        "claude": bundled("ClaudeCode"),
        "antigravity": bundled("Antigravity", scale: 1.35),
        "opencode": bundled("OpenCode", template: true, scale: 0.9),
        "cursor": bundled("Cursor", template: true, scale: 0.9),
        "copilot": bundled("Copilot", template: true, scale: 0.9),
        "gemini": bundled("Gemini", scale: 0.9),
        "aider": bundled("Aider", opaque: true, scale: 0.9),
        "goose": bundled("Goose", template: true, scale: 0.9),
        "amp": bundled("Amp", template: true, scale: 0.9),
        "qwen": bundled("Qwen", scale: 0.9),
        "muse": bundled("Muse"),
        "grok": bundled("Grok", template: true),
        "crush": bundled("Crush"),
        "pi": bundled("Pi", template: true),
        "hermes": bundled("Hermes", template: true),
        "openclaw": bundled("OpenClaw"),
        "openhands": bundled("OpenHands"),
        "cline": bundled("Cline", template: true),
        "kilo": bundled("Kilo", template: true),
        "kimi": bundled("Kimi", template: true),
        "kiro": bundled("Kiro", opaque: true),
        "vibe": bundled("Vibe"),
        "deepseek": bundled("DeepSeek"),
        "droid": bundled("Factory", opaque: true),
        "omp": bundled("OMP", opaque: true),
    ].compactMapValues { $0 }

    /// Where an icon chosen for the custom harness `name` is stored.
    static func customIconURL(for name: String) -> URL {
        let safe = name.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }
        return AppRuntime.applicationSupportDirectory()
            .appendingPathComponent("agent-icons", isDirectory: true)
            .appendingPathComponent(String(safe) + ".png")
    }

    nonisolated(unsafe) private static var customCache: [String: (Date, NSImage)] = [:]

    static func resolve(_ providerID: String) -> AgentLogo? {
        if let logo = builtIn[providerID] { return logo }
        guard providerID.hasPrefix("local:") else { return nil }
        let name = String(providerID.dropFirst(6))
        let url = customIconURL(for: name)
        if let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate {
            if let (date, image) = customCache[name], date == modified { return AgentLogo(image: image, opaque: true) }
            if let image = NSImage(contentsOf: url) {
                customCache[name] = (modified, image)
                return AgentLogo(image: image, opaque: true)
            }
        }
        return CatalogAgent.match(name).flatMap { builtIn[$0.id] }
    }

    /// Store the approved preview as a 144-pixel PNG.
    static func saveCustomIcon(_ image: NSImage, for name: String) throws {
        let side = 144
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else {
            throw CocoaError(.fileWriteUnknown)
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        // Aspect-fill into the square.
        let scale = max(CGFloat(side) / image.size.width, CGFloat(side) / image.size.height)
        let drawn = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        image.draw(in: NSRect(x: (CGFloat(side) - drawn.width) / 2, y: (CGFloat(side) - drawn.height) / 2,
                              width: drawn.width, height: drawn.height))
        NSGraphicsContext.restoreGraphicsState()
        guard let png = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        let url = customIconURL(for: name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try png.write(to: url, options: .atomic)
        customCache[name] = nil
    }

    static func removeCustomIcon(for name: String) {
        try? FileManager.default.removeItem(at: customIconURL(for: name))
        customCache[name] = nil
    }
}

/// Initials on a colored rounded square; the color is stable for a given name.
struct Monogram: View {
    let name: String
    let size: CGFloat

    private var initials: String {
        let words = name.split { !$0.isLetter && !$0.isNumber }
        let letters = words.count > 1 ? words.prefix(2).compactMap(\.first) : Array(name.filter(\.isLetter).prefix(2))
        return String(letters).uppercased()
    }

    private var color: Color { Self.color(for: name) }

    static func color(for name: String) -> Color {
        // FNV-1a so the color doesn't change between launches (String.hashValue is seeded).
        let hash = name.lowercased().unicodeScalars.reduce(UInt32(2166136261)) { ($0 ^ $1.value) &* 16777619 }
        return Color(hue: Double(hash % 360) / 360, saturation: 0.55, brightness: 0.78)
    }

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.24)
            .fill(color)
            .overlay {
                Text(initials.isEmpty ? "?" : initials)
                    .font(.system(size: size * (initials.count > 1 ? 0.42 : 0.55), weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .minimumScaleFactor(0.5)
            }
            .frame(width: size, height: size)
    }
}

private struct RemainingSector: Shape {
    let fraction: Double

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        return Path { path in
            path.move(to: center)
            path.addArc(center: center, radius: max(rect.width, rect.height),
                        startAngle: .degrees(270 - 360 * fraction),
                        endAngle: .degrees(270), clockwise: false)
            path.closeSubpath()
        }
    }
}

#Preview("Logo quota levels") {
    VStack(spacing: 12) {
        ForEach(["antigravity", "claude", "codex"], id: \.self) { provider in
            HStack(spacing: 16) {
                ForEach([1.0, 0.75, 0.5, 0.25, 0.0], id: \.self) { fraction in
                    ProviderGauge(providerID: provider, remaining: fraction, size: 22)
                }
            }
        }
    }
    .padding()
}

struct ProviderSection: View {
    let providerID: String
    let state: ProviderState
    var now: Date = .now

    private var remaining: Double? {
        switch state {
        case .ok(let usage):
            usage.tightestBucket?.remainingFraction
        case .failed:
            nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ProviderGauge(providerID: providerID, remaining: remaining, size: 22)

                Text(ProviderDisplay.displayName(for: providerID))
                    .font(.subheadline.weight(.semibold))

                Spacer()
            }

            switch state {
            case .ok(let usage):
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(usage.groups.enumerated()), id: \.offset) { _, group in
                        VStack(alignment: .leading, spacing: 8) {
                            if let name = group.name {
                                Text(name)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                            }

                            ForEach(group.buckets) { bucket in
                                BucketRow(bucket: bucket, provider: providerID, now: now)
                            }
                        }
                    }
                }

            case .failed(let message, let lastGood):
                VStack(alignment: .leading, spacing: 4) {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if let lastGood {
                        Text(staleSummary(for: lastGood))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
    }

    private func staleSummary(for usage: ProviderUsage) -> String {
        let age = RelativeAgeFormatter.ago(from: usage.fetchedAt, now: now)
        let percentages = usage.groups
            .flatMap(\.buckets)
            .map { "\($0.remainingPercent)%" }

        if percentages.isEmpty {
            return "last good \(age)"
        }
        return "last good \(age) · \(percentages.joined(separator: " / "))"
    }
}

#Preview("ProviderSection · Normal · Light") {
    let now = Date()
    VStack(alignment: .leading, spacing: 16) {
        ProviderSection(
            providerID: "claude",
            state: .ok(ProviderUsage(
                providerID: "claude",
                groups: [
                    BucketGroup(name: nil, buckets: [
                        Bucket(id: "session", label: "Session", remainingFraction: 0.57, resetsAt: now.addingTimeInterval(2 * 3600 + 20 * 60)),
                        Bucket(id: "week", label: "This week", remainingFraction: 0.86, resetsAt: now.addingTimeInterval(6 * 86400)),
                    ])
                ],
                fetchedAt: now
            )),
            now: now
        )
        Divider()
        ProviderSection(
            providerID: "antigravity",
            state: .ok(ProviderUsage(
                providerID: "antigravity",
                groups: [
                    BucketGroup(name: "Gemini Models", buckets: [
                        Bucket(id: "5h", label: "5 hours", remainingFraction: 0.60, resetsAt: now.addingTimeInterval(3 * 3600)),
                        Bucket(id: "weekly", label: "This week", remainingFraction: 0.90, resetsAt: now.addingTimeInterval(5 * 86400)),
                    ])
                ],
                fetchedAt: now
            )),
            now: now
        )
    }
    .frame(width: 276)
    .padding()
    .preferredColorScheme(.light)
}

#Preview("ProviderSection · Normal · Dark") {
    let now = Date()
    VStack(alignment: .leading, spacing: 16) {
        ProviderSection(
            providerID: "claude",
            state: .ok(ProviderUsage(
                providerID: "claude",
                groups: [
                    BucketGroup(name: nil, buckets: [
                        Bucket(id: "session", label: "Session", remainingFraction: 0.57, resetsAt: now.addingTimeInterval(2 * 3600 + 20 * 60)),
                        Bucket(id: "week", label: "This week", remainingFraction: 0.86, resetsAt: now.addingTimeInterval(6 * 86400)),
                    ])
                ],
                fetchedAt: now
            )),
            now: now
        )
        Divider()
        ProviderSection(
            providerID: "antigravity",
            state: .ok(ProviderUsage(
                providerID: "antigravity",
                groups: [
                    BucketGroup(name: "Gemini Models", buckets: [
                        Bucket(id: "5h", label: "5 hours", remainingFraction: 0.60, resetsAt: now.addingTimeInterval(3 * 3600)),
                        Bucket(id: "weekly", label: "This week", remainingFraction: 0.90, resetsAt: now.addingTimeInterval(5 * 86400)),
                    ])
                ],
                fetchedAt: now
            )),
            now: now
        )
    }
    .frame(width: 276)
    .padding()
    .preferredColorScheme(.dark)
}

#Preview("ProviderSection · Low · Light") {
    let now = Date()
    VStack(alignment: .leading, spacing: 16) {
        ProviderSection(
            providerID: "claude",
            state: .ok(ProviderUsage(
                providerID: "claude",
                groups: [
                    BucketGroup(name: nil, buckets: [
                        Bucket(id: "session", label: "Session", remainingFraction: 0.22, resetsAt: now.addingTimeInterval(90 * 60)),
                        Bucket(id: "week", label: "This week", remainingFraction: 0.09, resetsAt: now.addingTimeInterval(2 * 86400)),
                    ])
                ],
                fetchedAt: now
            )),
            now: now
        )
    }
    .frame(width: 276)
    .padding()
    .preferredColorScheme(.light)
}

#Preview("ProviderSection · Low · Dark") {
    let now = Date()
    VStack(alignment: .leading, spacing: 16) {
        ProviderSection(
            providerID: "claude",
            state: .ok(ProviderUsage(
                providerID: "claude",
                groups: [
                    BucketGroup(name: nil, buckets: [
                        Bucket(id: "session", label: "Session", remainingFraction: 0.22, resetsAt: now.addingTimeInterval(90 * 60)),
                        Bucket(id: "week", label: "This week", remainingFraction: 0.09, resetsAt: now.addingTimeInterval(2 * 86400)),
                    ])
                ],
                fetchedAt: now
            )),
            now: now
        )
    }
    .frame(width: 276)
    .padding()
    .preferredColorScheme(.dark)
}

#Preview("ProviderSection · Failed · Light") {
    let now = Date()
    VStack(alignment: .leading, spacing: 16) {
        ProviderSection(
            providerID: "antigravity",
            state: .failed(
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
            now: now
        )
        Divider()
        ProviderSection(
            providerID: "claude",
            state: .failed(message: "claude binary not found", lastGood: nil),
            now: now
        )
    }
    .frame(width: 276)
    .padding()
    .preferredColorScheme(.light)
}

#Preview("ProviderSection · Failed · Dark") {
    let now = Date()
    VStack(alignment: .leading, spacing: 16) {
        ProviderSection(
            providerID: "antigravity",
            state: .failed(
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
            now: now
        )
        Divider()
        ProviderSection(
            providerID: "claude",
            state: .failed(message: "claude binary not found", lastGood: nil),
            now: now
        )
    }
    .frame(width: 276)
    .padding()
    .preferredColorScheme(.dark)
}
