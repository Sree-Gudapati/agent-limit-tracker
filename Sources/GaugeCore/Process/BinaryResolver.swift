import Foundation

/// Resolves the absolute path to a CLI binary (`claude`, `agy`) without relying on
/// the process's inherited `PATH`.
///
/// Apps launched via LaunchServices — double-clicked from Finder, or started at
/// login — do not inherit the user's shell `PATH`. A bare `Process` launch of
/// `claude` or `agy` that depends on `PATH` will fail with "command not found"
/// even though the binary is installed. This resolver searches a fixed set of
/// known install locations and a reconstructed login `PATH` instead.
public struct BinaryResolver: Sendable {
    /// Full paths to specific binaries known to live at a fixed location.
    private static let knownBinaryPaths: [String] = [
        "~/.gemini/bin/agy",
        "~/.local/bin/agy",
        "~/.local/bin/opencode",
        "~/.opencode/bin/opencode",
        "~/.local/bin/claude",
        "~/.local/bin/codex",
        "~/.claude/local/claude",
    ]

    /// Directories known to contain installed binaries.
    private static let knownBinaryDirectories: [String] = [
        "/usr/local/bin",
        "/opt/homebrew/bin",
    ]

    // `FileManager` isn't `Sendable` in the SDK, but its documented contract
    // guarantees the methods used here (existence/executability checks) are
    // safe to call from multiple threads.
    private nonisolated(unsafe) let fileManager: FileManager
    private let overrides: [String: String]
    private let searchPaths: [String]

    public init(
        fileManager: FileManager = .default,
        overrides: [String: String] = [:],
        searchPaths: [String]? = nil
    ) {
        self.fileManager = fileManager
        self.overrides = overrides
        self.searchPaths = searchPaths ?? Self.defaultSearchPaths()
    }

    /// Known install locations plus each directory of a reconstructed login `PATH`.
    private static func defaultSearchPaths() -> [String] {
        var paths = knownBinaryPaths.map { ($0 as NSString).expandingTildeInPath }
        paths.append(contentsOf: knownBinaryDirectories)

        if let path = ProcessInfo.processInfo.environment["PATH"] {
            paths.append(contentsOf: path.split(separator: ":").map(String.init))
        }

        return paths
    }

    /// Resolves `name` to an absolute, executable `URL`.
    ///
    /// Search order: user override → known install locations → each directory
    /// of a reconstructed login `PATH`.
    public func resolve(_ name: String) throws -> URL {
        if let overridePath = overrides[name] {
            let expanded = (overridePath as NSString).expandingTildeInPath
            if isExecutable(expanded) {
                return URL(fileURLWithPath: expanded)
            }
        }

        for path in searchPaths {
            let expanded = (path as NSString).expandingTildeInPath
            let candidate = candidatePath(forEntry: expanded, name: name)
            if isExecutable(candidate) {
                return URL(fileURLWithPath: candidate)
            }
        }

        throw ResolveError.notFound(name)
    }

    private func isExecutable(_ path: String) -> Bool {
        var directory: ObjCBool = false
        return fileManager.fileExists(atPath: path, isDirectory: &directory)
            && !directory.boolValue && fileManager.isExecutableFile(atPath: path)
    }

    /// `entry` may already point to a specific binary (e.g. `~/.local/bin/claude`)
    /// or be a directory to search for `name` within (e.g. `/usr/local/bin`). An
    /// entry whose last path component already equals `name` is the former;
    /// otherwise it's treated as a directory.
    private func candidatePath(forEntry entry: String, name: String) -> String {
        if (entry as NSString).lastPathComponent == name {
            return entry
        }

        return (entry as NSString).appendingPathComponent(name)
    }
}

public enum ResolveError: Error, Equatable {
    case notFound(String)
}
