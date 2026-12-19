import Testing
@testable import GaugeCore
import Foundation

private func makeTempDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("BinaryResolverTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private func makeExecutableFile(in dir: URL, named name: String) throws -> URL {
    let fileURL = dir.appendingPathComponent(name)
    try Data().write(to: fileURL)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fileURL.path)
    return fileURL
}

private func makeNonExecutableFile(in dir: URL, named name: String) throws -> URL {
    let fileURL = dir.appendingPathComponent(name)
    try Data().write(to: fileURL)
    try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: fileURL.path)
    return fileURL
}

@Test func overrideWinsOverSearchPaths() throws {
    let overrideDir = try makeTempDir()
    let searchDir = try makeTempDir()
    defer {
        try? FileManager.default.removeItem(at: overrideDir)
        try? FileManager.default.removeItem(at: searchDir)
    }

    let overrideBinary = try makeExecutableFile(in: overrideDir, named: "claude")
    _ = try makeExecutableFile(in: searchDir, named: "claude")

    let resolver = BinaryResolver(
        overrides: ["claude": overrideBinary.path],
        searchPaths: [searchDir.path]
    )

    let resolved = try resolver.resolve("claude")
    #expect(resolved.path == overrideBinary.path)
}

@Test func findsExecutableInSearchPath() throws {
    let searchDir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: searchDir) }

    let binary = try makeExecutableFile(in: searchDir, named: "agy")

    let resolver = BinaryResolver(searchPaths: [searchDir.path])

    let resolved = try resolver.resolve("agy")
    #expect(resolved.path == binary.path)
}

@Test func skipsNonExecutableFileOfSameName() throws {
    let firstDir = try makeTempDir()
    let secondDir = try makeTempDir()
    defer {
        try? FileManager.default.removeItem(at: firstDir)
        try? FileManager.default.removeItem(at: secondDir)
    }

    _ = try makeNonExecutableFile(in: firstDir, named: "claude")
    let realBinary = try makeExecutableFile(in: secondDir, named: "claude")

    let resolver = BinaryResolver(searchPaths: [firstDir.path, secondDir.path])

    let resolved = try resolver.resolve("claude")
    #expect(resolved.path == realBinary.path)
}

@Test func throwsNotFoundWhenAbsent() throws {
    let searchDir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: searchDir) }

    let resolver = BinaryResolver(searchPaths: [searchDir.path])

    #expect(throws: ResolveError.notFound("nope")) {
        try resolver.resolve("nope")
    }
}
