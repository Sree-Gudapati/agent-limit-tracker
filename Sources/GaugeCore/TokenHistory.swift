import Foundation
import SQLite3

/// Token counts split by kind. `unclassified` holds totals a source didn't break down.
public struct TokenBreakdown: Sendable, Hashable {
    public var input = 0
    public var output = 0
    public var reasoning = 0
    public var cacheRead = 0
    public var cacheWrite = 0
    public var unclassified = 0

    public init(input: Int = 0, output: Int = 0, reasoning: Int = 0,
                cacheRead: Int = 0, cacheWrite: Int = 0, unclassified: Int = 0) {
        (self.input, self.output, self.reasoning) = (input, output, reasoning)
        (self.cacheRead, self.cacheWrite, self.unclassified) = (cacheRead, cacheWrite, unclassified)
    }

    public var total: Int { excludingCache + cacheRead + cacheWrite }
    /// Tokens the model newly read or wrote; cached context is excluded.
    public var excludingCache: Int { input + output + reasoning + unclassified }
    public func count(includingCache: Bool) -> Int { includingCache ? total : excludingCache }

    public static func + (a: Self, b: Self) -> Self {
        Self(input: a.input + b.input, output: a.output + b.output, reasoning: a.reasoning + b.reasoning,
             cacheRead: a.cacheRead + b.cacheRead, cacheWrite: a.cacheWrite + b.cacheWrite,
             unclassified: a.unclassified + b.unclassified)
    }

    static func += (a: inout Self, b: Self) { a = a + b }

    /// Drops implausible values so one corrupt record can't dominate the chart.
    var isPlausible: Bool {
        [input, output, reasoning, cacheRead, cacheWrite, unclassified].allSatisfy { (0...1_000_000_000).contains($0) }
    }
}

/// Which harness produced the tokens, and which provider and model served them.
public struct ActivitySource: Sendable, Hashable {
    public let harness: String
    /// A normalized provider ID such as `anthropic`, or `unknown`.
    public let provider: String
    public let model: String?

    public init(harness: String, provider: String?, model: String?) {
        self.harness = harness
        self.provider = ActivityProvider.normalize(provider)
        let model = model?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.model = model?.isEmpty == false ? String(model!.prefix(64)) : nil
    }
}

public enum ActivityProvider {
    public static let unknown = "unknown"

    /// Folds the many spellings harnesses use for the same provider into one ID.
    public static func normalize(_ raw: String?) -> String {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !raw.isEmpty else {
            return unknown
        }
        switch raw {
        case "anthropic", "claude", "claude-code", "claude-agent", "claude-agent-sdk": return "anthropic"
        case "openai", "codex", "chatgpt": return "openai"
        case "google", "gemini", "google-vertex", "vertex", "antigravity": return "google"
        default: return String(raw.prefix(40))
        }
    }

    public static func displayName(for id: String) -> String {
        switch id {
        case "anthropic": "Anthropic"
        case "openai": "OpenAI"
        case "google": "Google"
        case "opencode": "OpenCode Zen"
        case "github-copilot": "GitHub Copilot"
        case "openrouter": "OpenRouter"
        case "xai": "xAI"
        case "deepseek": "DeepSeek"
        case "mistral": "Mistral"
        case unknown: "Unknown provider"
        default: id
        }
    }
}

/// Seven local calendar days, oldest first. Only aggregate counts are kept; no conversation text.
public struct TokenHistory: Sendable {
    public let days: [Date]
    /// Harnesses that were scanned, including ones with no records.
    public private(set) var harnesses: Set<String> = []
    public private(set) var activity: [ActivitySource: [TokenBreakdown]] = [:]
    public private(set) var incomplete: Set<String> = []
    private let calendar: Calendar
    private let now: Date

    init(now: Date, calendar: Calendar) {
        self.now = now
        self.calendar = calendar
        let today = calendar.startOfDay(for: now)
        days = (-6...0).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
    }

    private var empty: [TokenBreakdown] { Array(repeating: TokenBreakdown(), count: days.count) }

    /// Daily breakdowns for sources that match every given filter.
    public func breakdowns(harness: String? = nil, provider: String? = nil, model: String? = nil) -> [TokenBreakdown] {
        var result = empty
        for (source, values) in activity
        where (harness == nil || source.harness == harness) && (provider == nil || source.provider == provider)
            && (model == nil || source.model == model) {
            for index in values.indices { result[index] += values[index] }
        }
        return result
    }

    /// Total tokens per day, cache included.
    public func series(for harness: String?) -> [Int] { breakdowns(harness: harness).map(\.total) }

    /// Per-harness daily totals, cache included.
    public var counts: [String: [Int]] {
        Dictionary(uniqueKeysWithValues: harnesses.map { ($0, series(for: $0)) })
    }

    public var providers: [String] { Set(activity.keys.map(\.provider)).sorted() }

    /// Model totals over the given days for matching sources, largest first.
    public func models(harness: String? = nil, provider: String? = nil, day: Int? = nil,
                       includingCache: Bool) -> [(name: String, count: Int)] {
        var totals: [String: Int] = [:]
        for (source, values) in activity
        where (harness == nil || source.harness == harness) && (provider == nil || source.provider == provider) {
            let slice = day.map { [values[$0]] } ?? values
            totals[source.model ?? "Unknown model", default: 0] += slice.reduce(0) { $0 + $1.count(includingCache: includingCache) }
        }
        return totals.filter { $0.value > 0 }.map { (name: $0.key, count: $0.value) }
            .sorted { $0.count == $1.count ? $0.name < $1.name : $0.count > $1.count }
    }

    public static func load(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                            now: Date = .now, calendar: Calendar = .current,
                            discovery: AgentDiscovery? = nil) -> Self {
        var result = Self(now: now, calendar: calendar)
        let agents = discovery ?? AgentDiscovery(resolver: BinaryResolver(searchPaths: []), home: home)
        result.harnesses = agents.tokenIDs
        result.readSessions(home: home)
        if result.harnesses.contains("antigravity") { result.readAntigravity(home: home) }
        if result.harnesses.contains("opencode") {
            result.readOpenCode(home.appendingPathComponent(".local/share/opencode/opencode.db"))
        }
        for agent in agents.local where result.harnesses.contains(agent.id) {
            guard let entries = try? UsageFile.read(agent.file).activityEntries else {
                result.incomplete.insert(agent.id)
                continue
            }
            for entry in entries {
                result.add(entry.breakdown, at: entry.timestamp,
                           source: ActivitySource(harness: agent.id, provider: entry.provider, model: entry.model))
            }
        }
        return result
    }

    private mutating func add(_ tokens: TokenBreakdown, at date: Date, source: ActivitySource) {
        guard tokens.total > 0, tokens.isPlausible, date <= now, date >= days[0],
              let index = days.firstIndex(of: calendar.startOfDay(for: date)) else { return }
        let blank = empty
        activity[source, default: blank][index] += tokens
    }

    private func recentFiles(_ directory: URL, extension ext: String) -> [URL] {
        let fm = FileManager.default
        guard let files = fm.enumerator(at: directory, includingPropertiesForKeys: [.contentModificationDateKey],
                                        options: [.skipsHiddenFiles]) else { return [] }
        var urls: [URL] = []
        for case let url as URL in files {
            if Task.isCancelled { break }
            guard url.pathExtension == ext else { continue }
            let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            if modified ?? now >= days[0] || (ext == "db" && fm.fileExists(atPath: url.path + "-wal")) {
                urls.append(url)
            }
        }
        return urls
    }

    private mutating func readSessions(home: URL) {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions.insert(.withFractionalSeconds)
        let plain = ISO8601DateFormatter()
        var seen = Set<String>()
        typealias JSON = [String: Any]
        for directory in [".claude/projects", ".codex/sessions", ".codex/archived_sessions"] {
            let claude = directory.hasPrefix(".claude")
            let harness = claude ? "claude" : "codex"
            guard harnesses.contains(harness) else { continue }
            let markers = (claude ? ["\"usage\""] : ["\"token_count\"", "\"turn_context\""]).map { Data($0.utf8) }
            for url in recentFiles(home.appendingPathComponent(directory), extension: "jsonl") {
                if Task.isCancelled { return }
                guard let file = fopen(url.path, "r") else { incomplete.insert(harness); continue }
                var line: UnsafeMutablePointer<CChar>?
                var capacity = 0
                defer { free(line); fclose(file) }
                var previous: TokenBreakdown?
                var model: String?
                while !Task.isCancelled {
                    let length = getline(&line, &capacity, file)
                    guard length > 0, let line else { break }
                    let data = Data(bytesNoCopy: line, count: length, deallocator: .none)
                    guard markers.contains(where: { data.range(of: $0) != nil }),
                          let row = try? JSONSerialization.jsonObject(with: data) as? JSON else { continue }
                    if !claude, row["type"] as? String == "turn_context" {
                        model = (row["payload"] as? JSON)?["model"] as? String ?? model
                        continue
                    }
                    guard let stamp = row["timestamp"] as? String,
                          let date = fractional.date(from: stamp) ?? plain.date(from: stamp) else { continue }
                    if claude {
                        guard row["type"] as? String == "assistant", let message = row["message"] as? JSON,
                              let usage = message["usage"] as? JSON else { continue }
                        let tokens = TokenBreakdown(
                            input: usage["input_tokens"] as? Int ?? 0, output: usage["output_tokens"] as? Int ?? 0,
                            cacheRead: usage["cache_read_input_tokens"] as? Int ?? 0,
                            cacheWrite: usage["cache_creation_input_tokens"] as? Int ?? 0)
                        guard tokens.total > 0, tokens.isPlausible else { continue }
                        if let id = message["id"] as? String, !seen.insert(id).inserted { continue }
                        add(tokens, at: date, source: ActivitySource(harness: harness, provider: "anthropic",
                                                                     model: message["model"] as? String))
                    } else {
                        guard let payload = row["payload"] as? JSON, payload["type"] as? String == "token_count",
                              let info = payload["info"] as? JSON else { continue }
                        let source = ActivitySource(harness: harness, provider: "openai", model: model)
                        let total = (info["total_token_usage"] as? JSON).flatMap(Self.codexUsage)
                        let last = (info["last_token_usage"] as? JSON).flatMap(Self.codexUsage)
                        // Codex repeats cumulative totals on rate-limit updates.
                        if let total {
                            defer { previous = total }
                            guard let previous, previous.total > 0 else { add(last ?? total, at: date, source: source); continue }
                            guard total.total != previous.total else { continue }
                            add(total.total > previous.total ? Self.difference(total, previous) : total, at: date, source: source)
                        } else if let last { add(last, at: date, source: source) }
                    }
                }
            }
        }
    }

    /// Codex reports cached input inside `input_tokens` and reasoning inside `output_tokens`.
    static func codexUsage(_ usage: [String: Any]) -> TokenBreakdown? {
        let int = { (key: String) in usage[key] as? Int }
        guard let total = int("total_tokens") ?? int("input_tokens").map({ $0 + (int("output_tokens") ?? 0) }),
              total >= 0 else { return nil }
        guard let input = int("input_tokens"), let output = int("output_tokens"), input >= 0, output >= 0,
              input + output == total else {
            return TokenBreakdown(unclassified: total)
        }
        let cached = min(max(int("cached_input_tokens") ?? 0, 0), input)
        let reasoning = min(max(int("reasoning_output_tokens") ?? 0, 0), output)
        return TokenBreakdown(input: input - cached, output: output - reasoning, reasoning: reasoning, cacheRead: cached)
    }

    /// Component-wise growth between two cumulative readings; unclassified if the parts don't add up.
    static func difference(_ a: TokenBreakdown, _ b: TokenBreakdown) -> TokenBreakdown {
        let parts = TokenBreakdown(input: a.input - b.input, output: a.output - b.output,
                                   reasoning: a.reasoning - b.reasoning, cacheRead: a.cacheRead - b.cacheRead,
                                   cacheWrite: a.cacheWrite - b.cacheWrite, unclassified: a.unclassified - b.unclassified)
        let values = [parts.input, parts.output, parts.reasoning, parts.cacheRead, parts.cacheWrite, parts.unclassified]
        return values.allSatisfy { $0 >= 0 } ? parts : TokenBreakdown(unclassified: a.total - b.total)
    }

    private mutating func readOpenCode(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path), !Task.isCancelled else { return }
        let since = Int(days[0].timeIntervalSince1970 * 1000)
        // Prefer the current table: migrated messages can also exist in the legacy table.
        // The current schema nests provider and model under `model`; the legacy one keeps them top-level.
        let success = readDatabase(url) { db in
            let table = db.hasSessionMessages ? "session_message" : "message"
            return db.rows("""
                SELECT time_created, json_object(
                  't', json(json_extract(data,'$.tokens')),
                  'p', COALESCE(json_extract(data,'$.model.providerID'), json_extract(data,'$.providerID')),
                  'm', COALESCE(json_extract(data,'$.model.id'), json_extract(data,'$.model.modelID'),
                                json_extract(data,'$.modelID'),
                                CASE WHEN json_type(data,'$.model') = 'text' THEN json_extract(data,'$.model') END))
                FROM \(table) WHERE time_created >= \(since) AND json_valid(data)
                AND json_type(data,'$.tokens') = 'object'
                """) { time, data in
                guard let row = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let fields = row["t"] as? [String: Any] else { return }
                let cache = fields["cache"] as? [String: Any]
                let tokens = TokenBreakdown(
                    input: fields["input"] as? Int ?? 0, output: fields["output"] as? Int ?? 0,
                    reasoning: fields["reasoning"] as? Int ?? 0,
                    cacheRead: cache?["read"] as? Int ?? 0, cacheWrite: cache?["write"] as? Int ?? 0)
                add(tokens, at: Date(timeIntervalSince1970: Double(time) / 1000),
                    source: ActivitySource(harness: "opencode", provider: row["p"] as? String, model: row["m"] as? String))
            }
        }
        if !success { incomplete.insert("opencode") }
    }

    private mutating func readAntigravity(home: URL) {
        let root = home.appendingPathComponent(".gemini/antigravity-cli/conversations")
        let source = ActivitySource(harness: "antigravity", provider: "google", model: nil)
        for url in recentFiles(root, extension: "db") {
            if Task.isCancelled { return }
            let success = readDatabase(url) { db in
                var dates: [Int: Date] = [:]
                let loaded = db.rows("SELECT idx, metadata FROM steps") { index, data in
                    if let seconds = Proto(data).message(1)?.number(1) {
                        dates[index] = Date(timeIntervalSince1970: Double(seconds))
                    }
                }
                guard loaded else { return false }
                return db.rows("SELECT idx, data FROM gen_metadata") { _, data in
                    let generation = Proto(data)
                    guard let usage = generation.message(1)?.message(4) else { return }
                    guard let index = generation.number(2) ?? generation.message(2)?.firstVarint,
                          let date = dates[index] else { incomplete.insert("antigravity"); return }
                    // Fields 2–5: input, output (includes thinking), cache writes, cache reads. Field 9: thinking.
                    let output = usage.number(3) ?? 0
                    let thinking = min(usage.number(9) ?? 0, output)
                    let tokens = TokenBreakdown(input: usage.number(2) ?? 0, output: output - thinking, reasoning: thinking,
                                                cacheRead: usage.number(5) ?? 0, cacheWrite: usage.number(4) ?? 0)
                    add(tokens, at: date, source: source)
                }
            }
            if !success { incomplete.insert("antigravity") }
        }
    }
}

private func readDatabase(_ url: URL, body: (TokenDatabase) -> Bool) -> Bool {
    var handle: OpaquePointer?
    defer { sqlite3_close(handle) }
    // A closed WAL database may lack shared-memory files. Avoid creating them.
    let hasWAL = FileManager.default.fileExists(atPath: url.path + "-wal")
    let uri = url.absoluteString + (hasWAL ? "?mode=ro" : "?mode=ro&immutable=1")
    guard sqlite3_open_v2(uri, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK,
          let handle else { return false }
    return body(TokenDatabase(handle: handle))
}

private struct TokenDatabase {
    let handle: OpaquePointer
    var hasSessionMessages: Bool {
        sqlite3_table_column_metadata(handle, nil, "session_message", "data", nil, nil, nil, nil, nil) == SQLITE_OK
    }

    func rows(_ sql: String, visit: (Int, Data) -> Void) -> Bool {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else { return false }
        while !Task.isCancelled {
            let status = sqlite3_step(statement)
            guard status == SQLITE_ROW else { return status == SQLITE_DONE }
            if let bytes = sqlite3_column_blob(statement, 1) {
                visit(Int(sqlite3_column_int64(statement, 0)), Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 1))))
            }
        }
        return false
    }
}
