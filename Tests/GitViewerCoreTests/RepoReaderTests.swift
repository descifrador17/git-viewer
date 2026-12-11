import Foundation
import Testing
@testable import GitViewerCore

@Suite struct RepoReaderTests {
    let runner = GitRunner()
    func reader(_ p: String) -> RepoReader { RepoReader(path: p, runner: runner) }

    /// A repo with one commit containing `a`.
    func seeded() throws -> Fixture {
        let f = try Fixture()
        try f.git("init"); try f.write("a", "1\n"); try f.git("add", "a"); try f.git("commit", "-m", "first")
        return f
    }

    @Test func summaryCounts() async throws {
        let f = try seeded()
        try f.write("a", "2\n"); try f.git("add", "a"); try f.write("a", "3\n"); try f.write("u", "x\n")
        let s = try await reader(f.path).summary()
        #expect(s.status.changedPathCount == 2 && s.status.changes(in: .staged).count == 1 && s.status.changes(in: .unstaged).count == 1)
        #expect(s.lastSubject == "first" && s.lastFetch == nil && s.inProgress == nil && s.status.branch.head == "main")
    }

    @Test func emptyRepo() async throws {
        let f = try Fixture(); try f.git("init")
        let s = try await reader(f.path).summary()
        #expect(s.lastSubject == nil && s.status.branch.head == "main")
        #expect(try await reader(f.path).history(scope: .all(includeRemotes: true), skip: 0).isEmpty)
    }

    @Test func detachedHead() async throws {
        let f = try seeded()
        try f.write("a", "2\n"); try f.git("commit", "-am", "two"); try f.git("checkout", "-q", "--detach", "HEAD~1")
        let r = reader(f.path)
        #expect(try await r.status().branch.head == nil)
        #expect(try await r.history(scope: .currentBranch, skip: 0).map(\.subject) == ["first"])
    }

    @Test func mergeConflict() async throws {
        let f = try seeded()
        try f.git("checkout", "-q", "-b", "side"); try f.write("a", "side\n"); try f.git("commit", "-am", "side")
        try f.git("checkout", "-q", "main"); try f.write("a", "main\n"); try f.git("commit", "-am", "main")
        try f.git("merge", "side")   // fails with a conflict
        let r = reader(f.path)
        let s = try await r.summary()
        #expect(s.inProgress == .merging)
        #expect(s.status.changes(in: .conflicted).map(\.path) == ["a"])
        let d = try await r.diff(.conflicted("a"))
        if case .hunks = d {} else { Issue.record("conflicted diff: \(d)") }
    }

    @Test func pagingAndStashExcluded() async throws {
        let f = try seeded()
        for i in 2...3 { try f.write("a", "\(i)\n"); try f.git("commit", "-am", "c\(i)") }
        try f.write("a", "wip\n"); try f.git("stash")
        let r = reader(f.path)
        let stash = try #require(try await r.stashes().first)
        #expect(stash.parents.count == 2)
        #expect(try await r.history(scope: .all(includeRemotes: true), skip: 0, limit: 2).count == 2)
        #expect(try await r.history(scope: .all(includeRemotes: true), skip: 2, limit: 2).count == 1)
        #expect(try await !r.history(scope: .all(includeRemotes: true), skip: 0).contains { $0.id == stash.sha })
    }

    @Test func refsWithUpstream() async throws {
        let origin = try seeded()
        let f = try Fixture()
        try f.git("clone", "-q", origin.path, "c")
        try f.write("c/b", "x\n"); try f.git("add", "b", in: "c"); try f.git("commit", "-m", "two", in: "c")
        let refs = try await reader(f.path + "/c").refs()
        let main = try #require(refs.first { $0.kind == .local && $0.name == "main" })
        #expect(main.upstream == "origin/main" && main.ahead == 1 && main.behind == 0)
        #expect(refs.contains { $0.kind == .remote && $0.name == "origin/main" })
    }

    @Test func commitAndRootFiles() async throws {
        let f = try seeded()
        try f.git("checkout", "-q", "-b", "side"); try f.write("s", "s\n"); try f.git("add", "s"); try f.git("commit", "-m", "side")
        try f.git("checkout", "-q", "main"); try f.write("m", "m\n"); try f.git("add", "m"); try f.git("commit", "-m", "main")
        try f.git("merge", "--no-ff", "-m", "merge", "side")
        let r = reader(f.path)
        let h = try await r.history(scope: .currentBranch, skip: 0)
        let root = try #require(h.last), merge = try #require(h.first)
        #expect(root.parents.isEmpty && merge.parents.count == 2)
        #expect(try await r.files(sha: root.id, parent: nil).map(\.path) == ["a"])
        #expect(try await r.files(sha: merge.id, parent: merge.parents[0]).map(\.path) == ["s"])
        let d = try await r.diff(.commit(sha: root.id, parent: nil, path: "a", orig: nil))
        if case .hunks = d {} else { Issue.record("root diff: \(d)") }
    }

    @Test func diffsOddFileName() async throws {
        let f = try seeded()
        let name = "dir with space/naïve (1).txt"
        try f.write(name, "hello\n")
        let r = reader(f.path)
        #expect(try await r.status().changes(in: .untracked).map(\.path) == ["dir with space/"])
        #expect(try await r.untrackedFiles(in: "dir with space/") == [name])
        guard case .hunks(let h) = try await r.diff(.untracked(name)) else { Issue.record("no hunks"); return }
        #expect(h[0].lines.map(\.kind) == [.add])
    }

    @Test func tooLargeUntracked() async throws {
        let f = try Fixture(); try f.git("init")
        try f.write("big.txt", String(repeating: "x\n", count: 6000))
        let r = reader(f.path)
        let d = try await r.diff(.untracked("big.txt"))
        if case .tooLarge = d {} else { Issue.record("expected tooLarge: \(d)") }
        let forced = try await r.diff(.untracked("big.txt"), force: true)
        if case .hunks = forced {} else { Issue.record("expected hunks when forced") }
    }

    @Test func nonRepoThrows() async throws {
        let f = try Fixture()
        await #expect(throws: GitError.self) { try await reader(f.path).summary() }
    }

    @Test func neverWritesToRepo() async throws {
        let f = try Fixture(); try f.git("init"); try f.write("a", "1\n"); try f.write("c", "1\n")
        try f.git("add", "a", "c"); try f.git("commit", "-m", "c"); try f.write("b", "x\n"); try f.git("stash", "-u")
        try await Task.sleep(for: .seconds(1.1))
        try f.write("c", "1\n"); try f.write("a", "2\n")   // c: same content, new mtime → plain `git status` would rewrite the index
        let index = f.path + "/.git/index"
        func snap() throws -> (Data, Date) {
            (try Data(contentsOf: URL(filePath: index)),
             try FileManager.default.attributesOfItem(atPath: index)[.modificationDate] as! Date)
        }
        let before = try snap()
        let r = reader(f.path)
        _ = try await r.summary()
        let h = try await r.history(scope: .all(includeRemotes: true), skip: 0)
        _ = try await r.refs(); _ = try await r.stashes(); _ = try await r.diff(.unstaged("a"))
        _ = try await r.files(sha: h[0].id, parent: h[0].parents.first)
        let after = try snap()
        #expect(before.0 == after.0 && before.1 == after.1)
        #expect(try FileManager.default.subpathsOfDirectory(atPath: f.path + "/.git").filter { $0.hasSuffix(".lock") }.isEmpty)
        try f.git("status")   // control: plain git DOES touch it, so this test is sensitive
        #expect(try snap().1 != before.1)
    }
}
