import Foundation
import Testing
@testable import GitViewerCore

@Suite struct WatchTests {
    let repos = ["/r/a", "/r/ab"], roots = ["/r"], ext = ["/ext/main/.git": ["/r/a"]]
    func route(_ p: String) -> Set<WatchAction> { EventRouter.route(p, repos: repos, roots: roots, gitDirOwners: ext) }

    @Test func workingTree() { #expect(route("/r/a/src/x.swift") == [.repo("/r/a", gitInternal: false)]) }
    @Test func prefixIsNotParent() { #expect(route("/r/ab/.git/refs/heads/main") == [.repo("/r/ab", gitInternal: true)]) }
    @Test func newCloneRescans() { #expect(route("/r/new/.git/HEAD") == [.rescan(root: "/r")]) }
    @Test func routesDeletedRepoPath() { #expect(route("/r/a") == [.repo("/r/a", gitInternal: false)]) }
    @Test func skipDirsIgnored() { #expect(route("/r/node_modules/x/y.js").isEmpty) }
    @Test func outsideIgnored() { #expect(route("/elsewhere/x").isEmpty) }
    @Test func externalWorktreeGitDir() { #expect(route("/ext/main/.git/refs/heads/x") == [.repo("/r/a", gitInternal: true)]) }

    // Review fix: only history-relevant git paths reload History/Branches/Stashes (spec: HEAD, refs, logs,
    // packed-refs, FETCH_HEAD). `git add` rewrites only the index and must not reset History.
    @Test func indexWriteIsNotAHistoryChange() {
        #expect(route("/r/a/.git/index") == [.repo("/r/a", gitInternal: false)])
        #expect(route("/r/a/.git/objects/ab/cdef") == [.repo("/r/a", gitInternal: false)])
        for p in ["HEAD", "logs/HEAD", "packed-refs", "FETCH_HEAD", "refs/stash"] {
            #expect(route("/r/a/.git/" + p) == [.repo("/r/a", gitInternal: true)], "\(p)")
        }
        #expect(route("/ext/main/.git/worktrees/x/index") == [.repo("/r/a", gitInternal: false)])
        #expect(route("/ext/main/.git/worktrees/x/HEAD") == [.repo("/r/a", gitInternal: true)])
    }

    // Review fix: a worktree whose main repo is also inside a root shares that repo's git dir, so events
    // there must reach both, not only the main repo.
    @Test func sharedGitDirsRouteToEveryOwner() {
        let commonDirs = ["/r/main": "/r/main/.git", "/r/wt": "/r/main/.git", "/r/solo": "/r/solo/.git", "/r/ext-wt": "/x/m/.git"]
        let (owners, unwatched) = EventRouter.gitDirOwners(commonDirs: commonDirs, roots: ["/r"])
        #expect(owners == ["/r/main/.git": ["/r/main", "/r/wt"], "/x/m/.git": ["/r/ext-wt"]])
        #expect(unwatched == ["/x/m/.git"])
        #expect(EventRouter.route("/r/main/.git/worktrees/wt/HEAD", repos: ["/r/main", "/r/solo", "/r/wt"], roots: ["/r"], gitDirOwners: owners)
                == [.repo("/r/main", gitInternal: true), .repo("/r/wt", gitInternal: true)])
    }

    @Test func watcherFires() async throws {
        let f = try Fixture(); let dir = canonicalPath(URL(filePath: f.path))
        let (stream, cont) = AsyncStream<[FileEvent]>.makeStream()
        let w = FileWatcher(paths: [dir]) { cont.yield($0) }
        w.start(); defer { w.stop() }
        try await Task.sleep(for: .milliseconds(300))
        try f.write("hello.txt", "x")
        let got = try await withThrowingTaskGroup(of: Bool.self) { g in
            g.addTask { for await e in stream where e.contains(where: { $0.path.hasPrefix(dir) }) { return true }; return false }
            g.addTask { try await Task.sleep(for: .seconds(3)); return false }
            defer { g.cancelAll() }
            return try await g.next()!
        }
        #expect(got)
    }
}
