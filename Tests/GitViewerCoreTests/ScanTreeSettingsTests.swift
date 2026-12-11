import Foundation
import Testing
@testable import GitViewerCore

@Suite struct ScanTreeSettingsTests {
    func layout() throws -> String {
        let f = try Fixture(); let fm = FileManager.default
        for d in ["clone-1/backend/.git", "clone-1/chat/.git", "clone-2/backend/.git", "clone-2/backend/inner/.git",
                  "node_modules/pkg/.git", ".hidden/repo/.git", "empty/folder", "a/b/c/d/e/f/g/h/i/deep/.git"] {
            try fm.createDirectory(atPath: f.path + "/" + d, withIntermediateDirectories: true)
        }
        try fm.createDirectory(atPath: f.path + "/wt/backend-wt", withIntermediateDirectories: true)
        try f.write("wt/backend-wt/.git", "gitdir: /elsewhere\n")   // worktree: .git is a file
        return canonicalPath(URL(filePath: f.path))
    }

    @Test func findsRepos() throws {
        let root = try layout()
        #expect(RepoScanner.findRepos(in: root).map { String($0.dropFirst(root.count + 1)) } ==
                ["clone-1/backend", "clone-1/chat", "clone-2/backend", "wt/backend-wt"])
    }

    @Test func rootIsRepo() throws {
        let root = try layout() + "/clone-1/backend"
        #expect(RepoScanner.findRepos(in: root) == [root])
    }

    @Test func missingRoot() { #expect(RepoScanner.findRepos(in: "/nope/\(UUID())").isEmpty) }

    @Test func buildsSortedPrunedTree() throws {
        let root = try layout(); let repos = RepoScanner.findRepos(in: root)
        let t = RepoTree.build(root: root, repos: repos) { $0.hasSuffix("clone-2") ? "A first" : URL(filePath: $0).lastPathComponent }
        #expect(t.children.map { URL(filePath: $0.path).lastPathComponent } == ["clone-2", "clone-1", "wt"])   // "empty" pruned
        #expect(t.children[1].children.map(\.isRepo) == [true, true])
    }

    @Test func pinnedSortFirst() throws {
        let root = try layout(); let repos = RepoScanner.findRepos(in: root)
        let pins: Set = [root + "/wt", root + "/clone-1/chat"]
        let t = RepoTree.build(root: root, repos: repos,
                               name: { $0.hasSuffix("clone-2") ? "A first" : URL(filePath: $0).lastPathComponent },
                               isPinned: pins.contains)
        #expect(t.children.map { URL(filePath: $0.path).lastPathComponent } == ["wt", "clone-2", "clone-1"])
        #expect(t.children[2].children.map { URL(filePath: $0.path).lastPathComponent } == ["chat", "backend"])   // at every level
    }

    @Test func pinsPersist() throws {
        let s = Settings(defaults: try #require(UserDefaults(suiteName: "gv-test-\(UUID())")))
        #expect(s.pinned.isEmpty)
        s.pinned = ["/r/a", "/r/b"]; #expect(s.pinned == ["/r/a", "/r/b"])
    }

    @Test func filterKeepsAncestorsAndSubtrees() throws {
        let root = try layout()
        let t = RepoTree.build(root: root, repos: RepoScanner.findRepos(in: root)) { URL(filePath: $0).lastPathComponent }
        let chat = try #require(RepoTree.filter(t) { $0.hasSuffix("/chat") })
        #expect(chat.children.count == 1 && chat.children[0].children.map(\.path) == [root + "/clone-1/chat"])
        let c2 = try #require(RepoTree.filter(t) { $0.hasSuffix("/clone-2") })
        #expect(c2.children[0].children.count == 1)
        #expect(RepoTree.filter(t) { _ in false } == nil)
    }

    @Test func aliases() throws {
        let s = Settings(defaults: try #require(UserDefaults(suiteName: "gv-test-\(UUID())")))
        s.setAlias("Notify work", for: "/r/clone-2"); #expect(s.alias(for: "/r/clone-2") == "Notify work")
        s.setAlias("   ", for: "/r/clone-2"); #expect(s.alias(for: "/r/clone-2") == nil)
        s.roots = ["/r"]; s.collapsed = ["/r"]; #expect(s.roots == ["/r"] && s.collapsed == ["/r"])
        s.selection = "/r/x"; #expect(s.selection == "/r/x")
    }
}
