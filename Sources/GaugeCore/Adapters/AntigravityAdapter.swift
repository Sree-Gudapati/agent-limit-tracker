import Foundation

/// Usage adapter for Antigravity (`agy usage --json`).
public struct AntigravityAdapter: UsageAdapter {
    public let providerID = "antigravity"
    public let displayName = "Antigravity"

    private let runner: CommandRunner
    private let resolveExecutable: @Sendable () throws -> URL
    private let timeout: Duration

    private static let windowLabels: [String: String] = [
        "weekly": "This week",
        "5h": "5 hours",
    ]

    public init(runner: CommandRunner, executable: URL, timeout: Duration = .seconds(15)) {
        self.init(runner: runner, resolveExecutable: { executable }, timeout: timeout)
    }

    public init(
        runner: CommandRunner,
        resolveExecutable: @Sendable @escaping () throws -> URL,
        timeout: Duration = .seconds(15)
    ) {
        self.runner = runner
        self.resolveExecutable = resolveExecutable
        self.timeout = timeout
    }

    public func fetch() async throws -> ProviderUsage {
        let executable: URL
        do {
            executable = try resolveExecutable()
        } catch let error as ResolveError {
            throw AdapterError.binaryUnavailable(Self.describe(resolveError: error))
        } catch let error as AdapterError {
            throw error
        } catch {
            throw AdapterError.binaryUnavailable(error.localizedDescription)
        }

        let output: String
        do {
            output = try await runner.run(
                executable: executable,
                arguments: ["usage", "--json"],
                timeout: timeout
            )
        } catch let error as CommandError {
            throw AdapterError.commandFailed(Self.describe(commandError: error))
        } catch let error as CancellationError {
            throw error
        } catch let error as AdapterError {
            throw error
        } catch {
            throw AdapterError.commandFailed(error.localizedDescription)
        }

        let groups = try Self.parse(json: Data(output.utf8))
        return ProviderUsage(providerID: providerID, groups: groups, fetchedAt: .now)
    }

    /// Parses the JSON output of `agy usage --json` into `BucketGroup` values.
    public static func parse(json: Data) throws -> [BucketGroup] {
        let envelope: Envelope
        do {
            envelope = try JSONDecoder().decode(Envelope.self, from: json)
        } catch let error as DecodingError {
            throw AdapterError.parseFailed(Self.describe(decodingError: error))
        } catch {
            throw AdapterError.parseFailed(error.localizedDescription)
        }

        let formatter = ISO8601DateFormatter()
        let fractionalFormatter = ISO8601DateFormatter()
        fractionalFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        return envelope.command.data.groups.map { rawGroup in
            // Show the session first while preserving other windows' relative order.
            let ordered = rawGroup.buckets.sorted { $0.window == "5h" && $1.window != "5h" }
            let buckets = ordered.map { rawBucket in
                let label = Self.windowLabels[rawBucket.window] ?? rawBucket.window
                let resetsAt = rawBucket.resetTime.flatMap {
                    formatter.date(from: $0) ?? fractionalFormatter.date(from: $0)
                }
                return Bucket(
                    id: rawBucket.id,
                    label: label,
                    remainingFraction: rawBucket.remainingFraction,
                    resetsAt: resetsAt
                )
            }
            return BucketGroup(name: rawGroup.name, buckets: buckets)
        }
    }

    private static func describe(resolveError: ResolveError) -> String {
        switch resolveError {
        case .notFound(let name):
            return "\(name) binary not found"
        }
    }

    private static func describe(commandError: CommandError) -> String {
        switch commandError {
        case .timedOut:
            return "agy command timed out"
        case .nonZeroExit(let code, let stderr):
            let trimmed = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "agy exited with code \(code)" : "agy exited with code \(code): \(trimmed)"
        case .launchFailed(let message):
            return "Failed to launch agy: \(message)"
        }
    }

    private static func describe(decodingError: DecodingError) -> String {
        switch decodingError {
        case .dataCorrupted(let context):
            return "Malformed JSON: \(context.debugDescription)"
        case .keyNotFound(let key, _):
            return "Missing key '\(key.stringValue)'"
        case .typeMismatch(let type, let context):
            return "Type mismatch for \(type): \(context.debugDescription)"
        case .valueNotFound(let type, let context):
            return "Missing value for \(type): \(context.debugDescription)"
        @unknown default:
            return decodingError.localizedDescription
        }
    }
}

private extension AntigravityAdapter {
    struct Envelope: Decodable {
        let command: CommandPayload
    }

    struct CommandPayload: Decodable {
        let data: UsageData
    }

    struct UsageData: Decodable {
        let groups: [RawGroup]
    }

    struct RawGroup: Decodable {
        let name: String?
        let buckets: [RawBucket]
    }

    struct RawBucket: Decodable {
        let id: String
        let window: String
        let remainingFraction: Double
        let resetTime: String?

        enum CodingKeys: String, CodingKey {
            case id
            case window
            case remainingFraction = "remaining_fraction"
            case resetTime = "reset_time"
        }
    }
}
