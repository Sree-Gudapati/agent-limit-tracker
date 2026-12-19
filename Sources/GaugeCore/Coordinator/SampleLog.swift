import Foundation

/// A single usage sample with timestamp, provider, bucket, and remaining quota fraction.
public struct Sample: Sendable, Codable, Equatable {
    public let timestamp: Date
    public let providerID: String
    public let bucketID: String
    public let remainingFraction: Double

    public init(timestamp: Date, providerID: String, bucketID: String, remainingFraction: Double) {
        self.timestamp = timestamp
        self.providerID = providerID
        self.bucketID = bucketID
        self.remainingFraction = remainingFraction
    }
}

/// An append-only log of usage samples, pruned to a rolling time window.
public struct SampleLog: Sendable {
    private let directory: URL
    private let retention: TimeInterval
    private let samplesPath: URL

    /// Initializes a sample log in the given directory.
    /// - Parameters:
    ///   - directory: Directory where `samples.json` will be stored.
    ///   - retention: Time interval in seconds to keep samples. Defaults to 7 days.
    public init(directory: URL, retention: TimeInterval = 7 * 24 * 3600) {
        self.directory = directory
        self.retention = retention
        self.samplesPath = directory.appendingPathComponent("samples.json")
    }

    /// Appends new samples to the log and prunes samples older than the retention window.
    /// - Parameters:
    ///   - samples: Array of samples to append.
    ///   - now: The current time, used as the reference point for pruning.
    /// - Throws: If file I/O fails.
    public func append(_ samples: [Sample], now: Date) throws {
        // Load existing samples
        var allSamples = load()

        // Add new samples
        allSamples.append(contentsOf: samples)

        // Prune samples older than retention window
        let cutoffTime = now.addingTimeInterval(-retention)
        allSamples.removeAll { $0.timestamp < cutoffTime }

        // Ensure cache directory exists before writing
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        // Write back to file
        let encoder = JSONEncoder()
        let data = try encoder.encode(allSamples)
        try data.write(to: samplesPath, options: .atomic)
    }

    /// Loads all samples from the log file.
    /// Returns an empty array if the file doesn't exist or is corrupt.
    /// - Returns: Array of samples, or empty if file is missing or corrupt.
    public func load() -> [Sample] {
        guard FileManager.default.fileExists(atPath: samplesPath.path) else {
            return []
        }

        do {
            let data = try Data(contentsOf: samplesPath)
            let decoder = JSONDecoder()
            return try decoder.decode([Sample].self, from: data)
        } catch {
            // Return empty array on any read or decode error
            return []
        }
    }
}
