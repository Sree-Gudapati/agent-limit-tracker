import Foundation

/// Contract implemented by each CLI-backed quota provider adapter.
public protocol UsageAdapter: Sendable {
    var providerID: String { get }
    var displayName: String { get }
    func fetch() async throws -> ProviderUsage
}

/// Errors surfaced by `UsageAdapter` implementations.
public enum AdapterError: Error, Equatable, Sendable {
    case parseFailed(String)
    case binaryUnavailable(String)
    case commandFailed(String)
}
