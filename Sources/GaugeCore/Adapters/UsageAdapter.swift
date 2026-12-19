import Foundation

/// Abstraction over a provider CLI adapter that fetches current usage quota.
public protocol UsageAdapter: Sendable {
    var providerID: String { get }
    var displayName: String { get }
    func fetch() async throws -> ProviderUsage
}

/// Errors surfaced by a `UsageAdapter`.
public enum AdapterError: Error, Equatable {
    case parseFailed(String), binaryUnavailable(String), commandFailed(String)
}
