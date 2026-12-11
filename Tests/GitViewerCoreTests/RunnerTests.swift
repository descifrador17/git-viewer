import Foundation
import Testing
@testable import GitViewerCore

@Suite struct RunnerTests {
    @Test func rejectsWrites() {
        for a in [["commit", "-m", "x"], ["fetch"], ["checkout", "main"], ["stash"], ["stash", "pop"],
                  ["worktree", "add", "x"], ["diff", "--output=/tmp/x"], ["-c", "a=b", "status"], []] {
            #expect(throws: GitError.self) { try GitRunner.validate(a) }
        }
    }

    @Test func allowsReads() throws {
        for a in [["status"], ["log", "-1"], ["stash", "list"], ["stash", "show", "stash@{0}"], ["worktree", "list"], ["diff", "--cached"]] {
            try GitRunner.validate(a)
        }
    }

    @Test func runsInRepo() async throws {
        let f = try Fixture(); try f.git("init")
        let r = try await GitRunner().run(["status", "--porcelain=v2", "--branch"], in: f.path)
        #expect(r.text.contains("# branch.head main"))
    }

    @Test func failureCarriesStderr() async throws {
        let f = try Fixture()   // not a repo
        await #expect(throws: GitError.self) { try await GitRunner().run(["log"], in: f.path) }
    }

    @Test func okStatusesAccepted() async throws {
        let f = try Fixture(); try f.write("a.txt", "x\n")
        let r = try await GitRunner().run(["diff", "--no-index", "--", "/dev/null", "a.txt"], in: f.path, okStatuses: [0, 1])
        #expect(r.status == 1 && r.text.contains("+x"))
    }
}

@Suite struct PathsTests {
    @Test func canonicalMatchesFSEventsSpelling() {
        #expect(canonicalPath(URL(filePath: "/var")) == "/private/var")          // FSEvents reports real paths
        #expect(canonicalPath(URL(filePath: "/tmp/")) == "/private/tmp")
        #expect(canonicalPath(URL(filePath: "/nope/\u{2603}/x/../y/")) == "/nope/\u{2603}/y")   // missing paths: standardized only
    }
}

extension RunnerTests {
    @Test func resolvesPastTheXcrunShim() {
        let p = GitRunner.resolveGitPath()
        #expect(FileManager.default.isExecutableFile(atPath: p))
        #expect(p != "/usr/bin/git")   // the shim re-launches git through xcrun on every call: ~2x slower
    }
}

extension RunnerTests {
    /// The runner must add little over launching git directly. Measured against bare posix_spawn+waitpid of the
    /// same command, under the same machine load, so a busy Mac doesn't fail it. The old `waitUntilExit()` runner
    /// (run-loop polling) took ~2.6× bare git; the current one is ~1×.
    @Test func callsAddLittleOverGitItself() async throws {
        let f = try Fixture(); try f.git("init")
        let r = GitRunner()
        let git = GitRunner.resolveGitPath()
        func bare() -> Duration {
            let start = ContinuousClock.now
            for _ in 0..<50 {
                var pid: pid_t = 0
                let args: [String] = [git, "-C", f.path, "rev-parse", "--git-dir"]
                var argv: [UnsafeMutablePointer<CChar>?] = args.map { strdup($0) }
                argv.append(nil)
                var actions: posix_spawn_file_actions_t?
                posix_spawn_file_actions_init(&actions)
                posix_spawn_file_actions_addopen(&actions, 1, "/dev/null", O_WRONLY, 0)
                posix_spawn(&pid, git, &actions, nil, argv, environ)
                var status: Int32 = 0
                waitpid(pid, &status, 0)
                posix_spawn_file_actions_destroy(&actions)
                argv.forEach { free($0) }
            }
            return ContinuousClock.now - start
        }
        func viaRunner() async throws -> Duration {
            let start = ContinuousClock.now
            for _ in 0..<50 { _ = try await r.run(["rev-parse", "--git-dir"], in: f.path) }
            return ContinuousClock.now - start
        }
        // best of two rounds each, interleaved, to damp scheduling noise
        var b = bare(), v = try await viaRunner()
        b = min(b, bare()); v = min(v, try await viaRunner())
        #expect(v < b * 1.6, "runner \(v) vs bare git \(b)")
    }
}
