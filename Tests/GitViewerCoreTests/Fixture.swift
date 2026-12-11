import Foundation
@testable import GitViewerCore

/// A throwaway directory for tests. Tests may write here with plain git; the app never writes.
struct Fixture {
    let path: String

    private static let isolateConfig: Void = {
        setenv("GIT_CONFIG_GLOBAL", "/dev/null", 1)
        setenv("GIT_CONFIG_NOSYSTEM", "1", 1)
    }()

    init() throws {
        _ = Self.isolateConfig
        let url = FileManager.default.temporaryDirectory.appending(path: "gv-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        path = canonicalPath(url)
    }

    @discardableResult
    func git(_ args: String..., in sub: String? = nil) throws -> String {
        let p = Process()
        p.executableURL = URL(filePath: "/usr/bin/git")
        p.arguments = ["-c", "user.name=T", "-c", "user.email=t@x", "-c", "init.defaultBranch=main"] + args
        p.currentDirectoryURL = URL(filePath: sub.map { path + "/" + $0 } ?? path)
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    func write(_ rel: String, _ text: String) throws {
        let url = URL(filePath: path + "/" + rel)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    func makeRepo(_ rel: String) throws -> String {
        try FileManager.default.createDirectory(atPath: path + "/" + rel, withIntermediateDirectories: true)
        try git("init", in: rel)
        return path + "/" + rel
    }
}
