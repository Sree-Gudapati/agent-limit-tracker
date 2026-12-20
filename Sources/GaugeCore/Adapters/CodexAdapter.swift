import Foundation

public struct CodexAdapter: UsageAdapter {
    public let providerID = "codex"
    public let displayName = "Codex"
    private let resolver: BinaryResolver

    public init(resolver: BinaryResolver = BinaryResolver()) {
        self.resolver = resolver
    }

    private struct Reply: Decodable {
        let id: Int
        let result: Limits?
        let error: Failure?
        struct Failure: Decodable { let message: String }
        struct Limits: Decodable { let rateLimits: Snapshot }
        struct Snapshot: Decodable {
            let primary: Window?
            let secondary: Window?
        }
        struct Window: Decodable {
            let usedPercent: Double
            let windowDurationMins: Int?
            let resetsAt: Double?

            func bucket(_ id: String) -> Bucket {
                let label = switch windowDurationMins {
                case 300: "5 hours"
                case 10080: "Weekly"
                case let minutes? where minutes > 0 && minutes % 60 == 0: "\(minutes / 60) hours"
                case let minutes? where minutes > 0: "\(minutes) min"
                default: id.capitalized
                }
                return Bucket(id: id, label: label, remainingFraction: (100 - usedPercent) / 100,
                              resetsAt: resetsAt.map(Date.init(timeIntervalSince1970:)))
            }
        }
    }

    private static let exchange = ProcessRunner.Exchange(request: """
    {"id":1,"method":"initialize","params":{"clientInfo":{"name":"gauge","version":"1"}}}
    {"method":"initialized"}
    {"id":2,"method":"account/rateLimits/read"}

    """, isReply: { data in
        struct Header: Decodable { let id: Int }
        return (try? JSONDecoder().decode(Header.self, from: data))?.id == 2
    })

    public func fetch() async throws -> ProviderUsage {
        guard let executable = try? resolver.resolve("codex") else {
            throw AdapterError.binaryUnavailable("Install the Codex CLI")
        }
        let output: String
        do {
            output = try await ProcessRunner().run(executable: executable, arguments: ["app-server"],
                                                   timeout: .seconds(15), exchange: Self.exchange)
        } catch CommandError.timedOut {
            throw AdapterError.commandFailed("Codex quota request timed out")
        } catch is CommandError {
            throw AdapterError.commandFailed("Could not run codex app-server")
        }
        return try parse(output)
    }

    func parse(_ output: String) throws -> ProviderUsage {
        for line in output.split(whereSeparator: \.isNewline) {
            guard let reply = try? JSONDecoder().decode(Reply.self, from: Data(line.utf8)),
                  reply.id == 2 else { continue }
            if let error = reply.error {
                let login = error.message.range(of: "auth|login|sign in|401", options: [.regularExpression, .caseInsensitive]) != nil
                throw AdapterError.commandFailed(login ? "Run codex login and sign in with ChatGPT" : "Codex quota request failed")
            }
            guard let limits = reply.result?.rateLimits else { break }
            let buckets = [limits.primary?.bucket("primary"), limits.secondary?.bucket("secondary")].compactMap { $0 }
            guard !buckets.isEmpty else {
                throw AdapterError.parseFailed("Codex reported no quota windows")
            }
            return ProviderUsage(providerID: providerID, groups: [BucketGroup(name: nil, buckets: buckets)], fetchedAt: Date())
        }
        throw AdapterError.parseFailed("Could not read Codex limits")
    }
}
