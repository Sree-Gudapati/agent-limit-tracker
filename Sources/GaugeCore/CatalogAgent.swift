import Foundation

/// Catalog recognition is independent of the availability of a usage adapter.
public struct CatalogAgent: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let command: String
    public let website: String
    public let install: String?
    public var builtIn: Bool { install != nil }
    private let keys: Set<String>

    private init(_ id: String, _ name: String, command: String? = nil, aliases: [String] = [],
                 website: String = "", install: String? = nil) {
        self.id = id
        self.name = name
        self.command = command ?? id
        self.website = website
        self.install = install
        keys = Set(([id, name, command ?? id] + aliases).map(Self.normalize))
    }

    public static let builtIns: [Self] = [
        .init("claude", "Claude Code", website: "https://claude.com/product/claude-code",
              install: "curl -fsSL https://claude.ai/install.sh | bash"),
        .init("codex", "Codex", aliases: ["OpenAI Codex"], website: "https://developers.openai.com/codex/cli",
              install: "brew install --cask codex"),
        .init("antigravity", "Antigravity", command: "agy", website: "https://antigravity.google/download",
              install: "curl -fsSL https://antigravity.google/cli/install.sh | bash"),
        .init("opencode", "OpenCode", website: "https://opencode.ai",
              install: "curl -fsSL https://opencode.ai/install | bash"),
    ]

    public static let featured: [Self] = [
        .init("copilot", "Copilot CLI", aliases: ["GitHub Copilot"], website: "https://github.com/features/copilot/cli"),
        .init("muse", "Muse Code", aliases: ["Meta Muse", "Meta Muse Code"], website: "https://dev.meta.ai/products/muse-code"),
        .init("cursor", "Cursor CLI", command: "cursor-agent", website: "https://cursor.com/cli"),
        .init("grok", "Grok Build", website: "https://docs.grok.com/build/overview"),
    ]

    public static let others: [Self] = featured + [
        .init("gemini", "Gemini CLI", aliases: ["Google Gemini"]),
        .init("aider", "Aider"),
        .init("goose", "Goose", aliases: ["Block Goose"]),
        .init("amp", "Amp", aliases: ["Amp Code"]),
        .init("qwen", "Qwen Code", aliases: ["Qwen Coder"]),
        .init("crush", "Crush", aliases: ["Charm Crush"]),
        .init("pi", "Pi", aliases: ["Pi Coding Agent", "Pi Agent"]),
        .init("hermes", "Hermes Agent"),
        .init("openclaw", "OpenClaw"),
        .init("openhands", "OpenHands"),
        .init("cline", "Cline"),
        .init("kilo", "Kilo Code"),
        .init("kimi", "Kimi Code"),
        .init("kiro", "Kiro", command: "kiro-cli"),
        .init("vibe", "Mistral Vibe"),
        .init("deepseek", "DeepSeek Harness", command: "dsh"),
        .init("droid", "Factory Droid", aliases: ["Factory"]),
        .init("omp", "Oh My Pi"),
    ]
    public static let all = builtIns + others

    private static func normalize(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    public static func match(_ name: String) -> Self? {
        guard name.count <= 32 else { return nil }
        var query = normalize(name)
        guard !query.isEmpty else { return nil }
        if let exact = all.first(where: { $0.keys.contains(query) }) { return exact }
        if query.hasSuffix("cli") { query.removeLast(3) }
        if let exact = all.first(where: { $0.keys.contains(query) }) { return exact }

        // Keep existing named variants like “Goose runner” without treating “Ample” as Amp.
        let words = name.lowercased().split { !$0.isLetter && !$0.isNumber }
        if words.count > 1, let first = words.first, first.count >= 4,
           let agent = all.first(where: { $0.keys.contains(String(first)) }) { return agent }
        guard query.count >= 4 else { return nil }
        let input = Array(query)
        var best = 0, second = 0
        var winner: Self?
        for agent in all {
            let score = agent.keys.map { similarity(input, Array($0)) }.max() ?? 0
            if score > best {
                second = best
                best = score
                winner = agent
            } else {
                second = max(second, score)
            }
        }
        return best - second >= 4 ? winner : nil
    }

    /// Rank close spellings and compact ordered subsequences. Short aliases require exact matches.
    private static func similarity(_ input: [Character], _ key: [Character]) -> Int {
        guard key.count >= 4, abs(input.count - key.count) <= 3 else { return 0 }
        let edits = distance(input, key)
        if edits == 1 && (key.count >= 5 || input.count >= 5) { return 95 }
        if edits == 1 && input.count == 4 && input.first == key.first && input.last == key.last { return 90 }
        if edits == 2 && min(input.count, key.count) >= 8 { return 80 }

        // fzf-style scoring: prefer matching starts, consecutive runs and fewer gaps.
        guard input.first == key.first, input.count < key.count,
              input.count * 8 >= key.count * 5 else { return 0 }
        var matched = 0, previous = -2, consecutive = 0
        for (index, letter) in key.enumerated() where letter == input[matched] {
            if index == previous + 1 { consecutive += 1 }
            previous = index
            matched += 1
            if matched == input.count {
                return 65 + consecutive - 3 * (key.count - input.count)
            }
        }
        return 0
    }

    /// Restricted Damerau–Levenshtein: adjacent transpositions cost one edit.
    private static func distance(_ a: [Character], _ b: [Character]) -> Int {
        var previous = Array(0...b.count)
        var older = previous
        for i in a.indices {
            var row = [i + 1]
            for j in b.indices {
                var cost = min(previous[j + 1] + 1, row[j] + 1, previous[j] + (a[i] == b[j] ? 0 : 1))
                if i > 0, j > 0, a[i] == b[j - 1], a[i - 1] == b[j] {
                    cost = min(cost, older[j - 1] + 1)
                }
                row.append(cost)
            }
            older = previous
            previous = row
        }
        return previous[b.count]
    }
}
