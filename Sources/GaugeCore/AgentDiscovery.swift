import Foundation

public struct LocalAgent: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let file: URL
    public let hasLimits: Bool
    public let hasTokens: Bool

    public init(name: String, file: URL) throws {
        let source = try UsageFile.read(file)
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        id = "local:" + self.name
        self.file = file.standardizedFileURL.resolvingSymlinksInPath()
        hasLimits = source.limits != nil
        hasTokens = source.activityEntries != nil
        guard !self.name.isEmpty, self.name.count <= 32 else {
            throw AgentFileError("Enter a name of 1–32 characters.")
        }
    }
}

public struct AgentDiscovery: Sendable, Hashable {
    public static let commands = ["antigravity": "agy", "claude": "claude", "codex": "codex", "opencode": "opencode"]
    public let binaries: [String: URL]
    public let histories: Set<String>
    public let disabled: Set<String>
    public let local: [LocalAgent]

    public init(resolver: BinaryResolver = BinaryResolver(),
                home: URL = FileManager.default.homeDirectoryForCurrentUser,
                disabled: Set<String> = [], local: [LocalAgent] = []) {
        binaries = Self.commands.compactMapValues { try? resolver.resolve($0) }
        let paths = [
            "antigravity": [".gemini/antigravity-cli/conversations"],
            "claude": [".claude/projects"],
            "codex": [".codex/sessions", ".codex/archived_sessions"],
            "opencode": [".local/share/opencode/opencode.db"],
        ]
        histories = Set(paths.compactMap { id, locations in
            locations.contains { FileManager.default.fileExists(atPath: home.appendingPathComponent($0).path) } ? id : nil
        })
        self.disabled = disabled
        self.local = local
    }

    public var detected: Set<String> { histories.union(binaries.keys).union(local.map(\.id)) }
    public var tokenIDs: Set<String> { detected.subtracting(disabled).subtracting(local.filter { !$0.hasTokens }.map(\.id)) }
    public var limitIDs: Set<String> {
        Set(binaries.keys).subtracting(["opencode"]).union(local.filter(\.hasLimits).map(\.id)).subtracting(disabled)
    }

    public func adapters() -> [any UsageAdapter] {
        let runner = ProcessRunner()
        var result: [any UsageAdapter] = []
        for id in limitIDs.sorted() {
            if let agent = local.first(where: { $0.id == id }) {
                result.append(FileAdapter(agent: agent))
            } else if let url = binaries[id] {
                switch id {
                case "claude": result.append(ClaudeAdapter(runner: runner, executable: url))
                case "antigravity": result.append(AntigravityAdapter(runner: runner, executable: url))
                case "codex": result.append(CodexAdapter(resolver: BinaryResolver(overrides: ["codex": url.path], searchPaths: [])))
                default: break
                }
            }
        }
        return result
    }
}

/// What Gauge can learn about an agent. Plan limits come from the provider; activity is local.
public struct HarnessCapabilities: Sendable, Hashable {
    public enum Attribution: Sendable, Hashable {
        /// Each record names its provider and model.
        case providerAndModel
        /// The agent only talks to one provider, so attribution is implied.
        case singleProvider(String)
        /// Present only if the usage file includes it.
        case fromFile
        case none
    }

    public let planLimits: Bool
    public let activitySource: String?
    public let attribution: Attribution
    /// Whether records name the model that served them.
    public var models = false

    public static func of(_ id: String, local: [LocalAgent] = []) -> Self {
        if let agent = local.first(where: { $0.id == id }) {
            return Self(planLimits: agent.hasLimits, activitySource: agent.hasTokens ? "Gauge JSON file" : nil,
                        attribution: agent.hasTokens ? .fromFile : .none)
        }
        switch id {
        case "claude": return Self(planLimits: true, activitySource: "Session logs", attribution: .singleProvider("anthropic"), models: true)
        case "codex": return Self(planLimits: true, activitySource: "Session logs", attribution: .singleProvider("openai"), models: true)
        case "antigravity": return Self(planLimits: true, activitySource: "Conversation databases",
                                        attribution: .singleProvider("google"))
        case "opencode": return Self(planLimits: false, activitySource: "Local database", attribution: .providerAndModel, models: true)
        default: return Self(planLimits: false, activitySource: nil, attribution: .none)
        }
    }

    /// A short description such as "Plan limits · Activity by provider and model".
    public var summary: String {
        var parts: [String] = []
        if planLimits { parts.append("Plan limits") }
        switch (activitySource, attribution) {
        case (nil, _): parts.append("No activity source")
        case (_, .providerAndModel): parts.append("Activity by provider and model")
        case (_, .fromFile): parts.append("Activity from file")
        default: parts.append(models ? "Activity by model" : "Activity")
        }
        return parts.joined(separator: " · ")
    }
}

struct AgentFileError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

struct UsageFile: Decodable {
    struct Limit: Decodable {
        let label: String
        let remainingPercent: Double
        let resetsAt: Date?
    }
    /// A `tokens` entry has a bare `count`; an `activity` entry may also split it by kind
    /// and name the provider and model. Either list accepts both shapes.
    struct Entry: Decodable {
        let timestamp: Date
        let provider: String?
        let model: String?
        let breakdown: TokenBreakdown

        private enum Keys: String, CodingKey {
            case timestamp, count, provider, model
            case inputTokens, outputTokens, reasoningTokens, cacheReadTokens, cacheWriteTokens
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            timestamp = try c.decode(Date.self, forKey: .timestamp)
            provider = try c.decodeIfPresent(String.self, forKey: .provider)
            model = try c.decodeIfPresent(String.self, forKey: .model)
            let int = { (key: Keys) in try c.decodeIfPresent(Int.self, forKey: key) }
            let parts = TokenBreakdown(input: try int(.inputTokens) ?? 0, output: try int(.outputTokens) ?? 0,
                                       reasoning: try int(.reasoningTokens) ?? 0,
                                       cacheRead: try int(.cacheReadTokens) ?? 0, cacheWrite: try int(.cacheWriteTokens) ?? 0)
            let hasParts = try [Keys.inputTokens, .outputTokens, .reasoningTokens, .cacheReadTokens, .cacheWriteTokens]
                .contains { try int($0) != nil }
            if let count = try int(.count) {
                // A count larger than its parts keeps the remainder as unclassified tokens.
                guard count >= parts.total else {
                    throw DecodingError.dataCorruptedError(forKey: .count, in: c, debugDescription: "count is less than its parts")
                }
                breakdown = parts + TokenBreakdown(unclassified: count - parts.total)
            } else if hasParts {
                breakdown = parts
            } else {
                throw DecodingError.keyNotFound(Keys.count, .init(codingPath: c.codingPath, debugDescription: "count or token fields"))
            }
        }
    }
    let limits: [Limit]?
    let tokens: [Entry]?
    let activity: [Entry]?

    var activityEntries: [Entry]? {
        tokens == nil && activity == nil ? nil : (tokens ?? []) + (activity ?? [])
    }

    static func read(_ url: URL) throws -> Self {
        guard url.isFileURL, url.pathExtension.lowercased() == "json",
              let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              info.isRegularFile == true, let size = info.fileSize, size <= 5_000_000 else {
            throw AgentFileError("Choose a local JSON file up to 5 MB.")
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let source = try? decoder.decode(Self.self, from: Data(contentsOf: url)),
              source.limits != nil || source.activityEntries != nil else {
            throw AgentFileError("Expected limits, tokens or activity in Gauge JSON format. Check the example and timestamps.")
        }
        let limits = source.limits ?? []
        let parts = (source.activityEntries ?? []).map(\.breakdown)
        guard limits.count <= 20, Set(limits.map(\.label)).count == limits.count,
              limits.allSatisfy({ !$0.label.isEmpty && $0.label.count <= 64 && (0...100).contains($0.remainingPercent) }),
              parts.allSatisfy({ b in
                  [b.input, b.output, b.reasoning, b.cacheRead, b.cacheWrite, b.unclassified]
                      .allSatisfy { (0..<1_000_000_000_000).contains($0) }
              }) else {
            throw AgentFileError("Check unique labels, percentages (0–100) and nonnegative token counts.")
        }
        return source
    }
}

private struct FileAdapter: UsageAdapter {
    let agent: LocalAgent
    var providerID: String { agent.id }
    var displayName: String { agent.name }

    func fetch() async throws -> ProviderUsage {
        guard let limits = try UsageFile.read(agent.file).limits, !limits.isEmpty else {
            throw AdapterError.parseFailed("No limits in usage file")
        }
        let buckets = limits.map {
            Bucket(id: $0.label, label: $0.label, remainingFraction: $0.remainingPercent / 100, resetsAt: $0.resetsAt)
        }
        return ProviderUsage(providerID: providerID, groups: [BucketGroup(name: nil, buckets: buckets)], fetchedAt: .now)
    }
}
