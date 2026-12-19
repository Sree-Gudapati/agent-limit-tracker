import Foundation

/// A disk cache for storing the last-good usage snapshots.
///
/// `load()` never throws—if the file is missing or corrupt, it returns an empty dictionary.
/// `save()` creates the directory if needed.
public struct UsageCache: Sendable {
    private let directory: URL
    private let cacheFileName = "usage-cache.json"

    public init(directory: URL) {
        self.directory = directory
    }

    /// Loads the cached usage snapshot from disk.
    ///
    /// Returns an empty dictionary if the file is absent or corrupt.
    /// Never throws.
    public func load() -> [String: ProviderUsage] {
        let filePath = directory.appendingPathComponent(cacheFileName)

        do {
            let data = try Data(contentsOf: filePath)
            let snapshot = try JSONDecoder().decode([String: ProviderUsage].self, from: data)
            return snapshot
        } catch {
            // File missing, corrupt, or decode error—return empty
            return [:]
        }
    }

    /// Saves the usage snapshot to disk.
    ///
    /// Creates the directory if it doesn't exist.
    public func save(_ snapshot: [String: ProviderUsage]) throws {
        // Create directory if missing
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: nil
        )

        let filePath = directory.appendingPathComponent(cacheFileName)
        let data = try JSONEncoder().encode(snapshot)
        try data.write(to: filePath, options: .atomic)
    }
}
