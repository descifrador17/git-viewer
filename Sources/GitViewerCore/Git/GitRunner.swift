import Foundation
import os

public struct GitResult: Sendable {
    public let stdout: Data
    public let stderr: String
    public let status: Int32
    public var text: String { String(decoding: stdout, as: UTF8.self) }
}

public enum GitError: Error, Equatable {
    case notAllowed(String), timedOut, failed(status: Int32, stderr: String), launch(String)
}

/// The only thing in the app that launches git. Read-only by construction: an allowlist of
/// subcommands, no optional locks (so `status` never rewrites the index), no prompts.
public actor GitRunner {
    public static let allowed: Set<String> = [
        "status", "log", "show", "diff", "diff-tree", "for-each-ref", "rev-parse", "rev-list", "ls-files", "cat-file",
    ]

    let gitPath: String
    let maxConcurrent: Int
    let timeout: Duration
    private var active = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    public init(gitPath: String = GitRunner.resolveGitPath(), maxConcurrent: Int = 6, timeout: Duration = .seconds(15)) {
        self.gitPath = gitPath
        self.maxConcurrent = maxConcurrent
        self.timeout = timeout
    }

    public static func resolveGitPath() -> String { resolvedGitPath }

    private static let resolvedGitPath: String = {
        let p = Process()
        p.executableURL = URL(filePath: "/bin/zsh")
        p.arguments = ["-lc", "command -v git"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return "/usr/bin/git" }
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        let last = text.split(separator: "\n").last.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        let found = last.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: last) ? last : "/usr/bin/git"
        return found == "/usr/bin/git" ? (xcrunGit() ?? found) : found
    }()

    /// `/usr/bin/git` is Apple's shim: it runs `xcrun` to find the selected developer dir's git on every call,
    /// roughly doubling each call's cost. Ask xcrun once for the same binary.
    private static func xcrunGit() -> String? {
        let p = Process()
        p.executableURL = URL(filePath: "/usr/bin/xcrun")
        p.arguments = ["--find", "git"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let path = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        p.waitUntilExit()
        return p.terminationStatus == 0 && FileManager.default.isExecutableFile(atPath: path) ? path : nil
    }

    public static func validate(_ args: [String]) throws {
        guard let cmd = args.first, !cmd.hasPrefix("-") else { throw GitError.notAllowed(args.joined(separator: " ")) }
        let sub = args.dropFirst().first ?? ""
        let ok = switch cmd {
        case "stash": sub == "list" || sub == "show"
        case "worktree": sub == "list"
        default: allowed.contains(cmd)
        }
        // `--output=<file>` makes diff/log write a file. Only options count, not paths after `--`.
        let options = args.prefix { $0 != "--" }
        guard ok, !options.contains(where: { $0.hasPrefix("--output") }) else {
            throw GitError.notAllowed(args.joined(separator: " "))
        }
    }

    public func run(_ args: [String], in dir: String, okStatuses: Set<Int32> = [0]) async throws -> GitResult {
        try Self.validate(args)
        await acquire()
        defer { release() }
        let result = try await Self.launch(git: gitPath, args: args, dir: dir, timeout: timeout)
        guard okStatuses.contains(result.status) else { throw GitError.failed(status: result.status, stderr: result.stderr) }
        return result
    }

    private func acquire() async {
        if active < maxConcurrent { active += 1; return }
        await withCheckedContinuation { waiters.append($0) }   // slot handed over by release()
    }

    private func release() {
        if waiters.isEmpty { active -= 1 } else { waiters.removeFirst().resume() }
    }

    private static func launch(git: String, args: [String], dir: String, timeout: Duration) async throws -> GitResult {
        let seconds = Double(timeout.components.seconds) + Double(timeout.components.attoseconds) / 1e18
        return try await withCheckedThrowingContinuation { cont in
            let p = Process()
            p.executableURL = URL(filePath: git)
            p.arguments = ["-c", "color.ui=never", "-c", "core.quotepath=off"] + args
            p.currentDirectoryURL = URL(filePath: dir)
            var env = ProcessInfo.processInfo.environment
            env["GIT_OPTIONAL_LOCKS"] = "0"
            env["GIT_TERMINAL_PROMPT"] = "0"
            env["GIT_PAGER"] = "cat"
            p.environment = env
            let out = Pipe(), err = Pipe()
            p.standardOutput = out
            p.standardError = err
            p.standardInput = FileHandle.nullDevice

            // Done when both pipes hit EOF and the process has exited. No thread waits on exit:
            // `waitUntilExit()` polls a run loop and added ~7 ms to every call.
            let group = DispatchGroup()
            let outData = OSAllocatedUnfairLock(initialState: Data())
            let errData = OSAllocatedUnfairLock(initialState: Data())
            group.enter()
            p.terminationHandler = { _ in group.leave() }
            do { try p.run() } catch {
                cont.resume(throwing: GitError.launch(error.localizedDescription)); return
            }
            // Drain both pipes at once: a full pipe would otherwise block git forever.
            for (pipe, sink) in [(out, outData), (err, errData)] {
                group.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    let d = pipe.fileHandleForReading.readDataToEndOfFile()
                    sink.withLock { $0 = d }
                    group.leave()
                }
            }
            let timedOut = OSAllocatedUnfairLock(initialState: false)
            let kill = DispatchWorkItem { [p] in
                timedOut.withLock { $0 = true }
                p.terminate()
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds, execute: kill)
            group.notify(queue: .global(qos: .userInitiated)) { [p] in
                kill.cancel()
                if timedOut.withLock({ $0 }) { cont.resume(throwing: GitError.timedOut); return }
                cont.resume(returning: GitResult(
                    stdout: outData.withLock { $0 },
                    stderr: String(decoding: errData.withLock { $0 }, as: UTF8.self),
                    status: p.terminationStatus))
            }
        }
    }
}
