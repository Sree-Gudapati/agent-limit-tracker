import Foundation

/// Fetches and parses Claude Code usage quota via `claude -p "/usage" --output-format json`.
public struct ClaudeAdapter: UsageAdapter {
    public let providerID: String = "claude"
    public let displayName: String = "Claude Code"

    private let runner: CommandRunner
    private let resolveExecutable: @Sendable () throws -> URL
    private let timeout: Duration
    private let now: @Sendable () -> Date

    public init(
        runner: CommandRunner,
        executable: URL,
        timeout: Duration = .seconds(15),
        now: @Sendable @escaping () -> Date = Date.init
    ) {
        self.init(
            runner: runner,
            resolveExecutable: { executable },
            timeout: timeout,
            now: now
        )
    }

    public init(
        runner: CommandRunner,
        resolveExecutable: @Sendable @escaping () throws -> URL,
        timeout: Duration = .seconds(15),
        now: @Sendable @escaping () -> Date = Date.init
    ) {
        self.runner = runner
        self.resolveExecutable = resolveExecutable
        self.timeout = timeout
        self.now = now
    }

    public func fetch() async throws -> ProviderUsage {
        let executable: URL
        do {
            executable = try resolveExecutable()
        } catch let error as ResolveError {
            throw AdapterError.binaryUnavailable(Self.describe(error))
        } catch let error as AdapterError {
            throw error
        } catch {
            throw AdapterError.binaryUnavailable(error.localizedDescription)
        }

        let output: String
        do {
            output = try await runner.run(
                executable: executable,
                arguments: ["-p", "/usage", "--output-format", "json"],
                timeout: timeout
            )
        } catch let error as CommandError {
            throw AdapterError.commandFailed(Self.describe(error, timeout: timeout))
        }

        let envelope: ClaudeEnvelope
        do {
            envelope = try JSONDecoder().decode(ClaudeEnvelope.self, from: Data(output.utf8))
        } catch {
            throw AdapterError.parseFailed("Failed to decode Claude JSON envelope: \(error.localizedDescription)")
        }

        if envelope.isError == true {
            throw AdapterError.commandFailed(envelope.result ?? "Claude CLI reported an error")
        }

        guard let result = envelope.result else {
            throw AdapterError.parseFailed("Claude JSON envelope missing result field")
        }

        let fetchedAt = now()
        let buckets = try Self.parse(result: result, now: fetchedAt)
        return ProviderUsage(
            providerID: providerID,
            groups: [BucketGroup(name: nil, buckets: buckets)],
            fetchedAt: fetchedAt
        )
    }

    /// Parses the prose `.result` field returned by `claude -p "/usage" --output-format json`.
    public static func parse(result: String, now: Date) throws -> [Bucket] {
        let sessionPattern = /^Current session:\s*(\d+(?:\.\d+)?)%\s*used(?:[^\n]*?resets\s+([^\n(]+?)\s*\(([^)\n]+)\))?/
            .anchorsMatchLineEndings()
        let weekPattern = /^Current week[^:\n]*:\s*(\d+(?:\.\d+)?)%\s*used(?:[^\n]*?resets\s+([^\n(]+?)\s*\(([^)\n]+)\))?/
            .anchorsMatchLineEndings()

        let session = try parseBucket(
            pattern: sessionPattern,
            in: result,
            id: "session",
            label: "Session",
            now: now
        )
        let week = try parseBucket(
            pattern: weekPattern,
            in: result,
            id: "week",
            label: "This week",
            now: now
        )
        return [session, week]
    }

    private static let resetFormats = [
        "MMM d 'at' h:mma yyyy",
        "MMM d 'at' ha yyyy",
    ]

    private static func parseBucket(
        pattern: Regex<(Substring, Substring, Substring?, Substring?)>,
        in text: String,
        id: String,
        label: String,
        now: Date
    ) throws -> Bucket {
        guard let match = text.firstMatch(of: pattern) else {
            throw AdapterError.parseFailed("Missing Claude usage line for '\(id)'")
        }
        guard let usedPercent = Double(match.output.1) else {
            throw AdapterError.parseFailed("Unparseable usage percentage for '\(id)': \(match.output.1)")
        }

        let resetsAt: Date?
        if let resetText = match.output.2, let tzIdentifier = match.output.3 {
            resetsAt = parseResetDate(
                String(resetText),
                timeZoneIdentifier: String(tzIdentifier),
                now: now
            )
        } else {
            resetsAt = nil
        }

        return Bucket(
            id: id,
            label: label,
            remainingFraction: 1.0 - usedPercent / 100.0,
            resetsAt: resetsAt
        )
    }

    private static func parseResetDate(
        _ rawText: String,
        timeZoneIdentifier: String,
        now: Date
    ) -> Date? {
        let trimmedZone = timeZoneIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedText = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let timeZone = TimeZone(identifier: trimmedZone), !trimmedText.isEmpty else {
            return nil
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let currentYear = calendar.component(.year, from: now)
        let candidateString = "\(trimmedText) \(currentYear)"

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = timeZone
        formatter.isLenient = false

        var parsed: Date?
        for format in resetFormats {
            formatter.dateFormat = format
            if let date = formatter.date(from: candidateString) {
                parsed = date
                break
            }
        }

        guard let date = parsed else {
            return nil
        }

        if date < now {
            return calendar.date(byAdding: .year, value: 1, to: date)
        }
        return date
    }

    private static func describe(_ error: ResolveError) -> String {
        switch error {
        case .notFound(let name):
            return "\(name) binary not found"
        }
    }

    private static func describe(_ error: CommandError, timeout: Duration) -> String {
        switch error {
        case .timedOut:
            return "claude timed out after \(timeout)"
        case .nonZeroExit(let code, let stderr):
            let trimmed = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "claude exited with status \(code)" : trimmed
        case .launchFailed(let message):
            return message
        }
    }
}

private struct ClaudeEnvelope: Decodable {
    let isError: Bool?
    let result: String?

    enum CodingKeys: String, CodingKey {
        case isError = "is_error"
        case result
    }
}
