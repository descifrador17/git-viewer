import Foundation
import Testing
@testable import GitViewerCore

@Suite struct SubmoduleTests {
    @Test func parsesPaths() {
        let text = """
        [submodule "core"]
        \tpath = libs/core
        \turl = https://example.com/core.git
        # a comment
        [submodule "ui"]
            path="ui"
            url = ../ui.git
        """
        #expect(GitModules.paths(in: text) == ["libs/core", "ui"])
    }

    @Test func rejectsEscapingPaths() {
        let text = "[submodule \"a\"]\npath = ../x\n[submodule \"b\"]\npath = /abs\n[submodule \"c\"]\npath = a/../../b\n[submodule \"d\"]\npath = ok"
        #expect(GitModules.paths(in: text) == ["ok"])
    }

    /// root/app (repo) with submodules libs/core, ui (which has widgets), and an unchecked-out "missing";
    /// plus an unlisted nested repo app/random.
    func layout() throws -> String {
        let f = try Fixture(); let fm = FileManager.default
        for d in ["app/.git", "app/libs/core", "app/ui/.git", "app/ui/widgets/.git", "app/missing", "app/random/.git"] {
            try fm.createDirectory(atPath: f.path + "/" + d, withIntermediateDirectories: true)
        }
        try f.write("app/libs/core/.git", "gitdir: ../../.git/modules/core\n")   // checked-out submodule: .git is a file
        try f.write("app/.gitmodules", "[submodule \"core\"]\n\tpath = libs/core\n[submodule \"ui\"]\n\tpath = ui\n[submodule \"missing\"]\n\tpath = missing\n")
        try f.write("app/ui/.gitmodules", "[submodule \"widgets\"]\n\tpath = widgets\n")
        return f.path
    }

    @Test func findsNestedSubmodules() throws {
        let root = try layout()
        #expect(RepoScanner.findRepos(in: root).map { String($0.dropFirst(root.count + 1)) }
                == ["app", "app/libs/core", "app/ui", "app/ui/widgets"])
    }

    @Test func skipsNotCheckedOut() throws {
        let root = try layout()
        #expect(!RepoScanner.findRepos(in: root).contains(root + "/app/missing"))
    }

    @Test func ignoresUnlistedNestedRepo() throws {
        let root = try layout()
        #expect(!RepoScanner.findRepos(in: root).contains(root + "/app/random"))
    }
}

extension SubmoduleTests {
    @Test func treeNestsSubmodules() {
        let r = "/r"
        let t = RepoTree.build(root: r, repos: ["/r/app", "/r/app/libs/core", "/r/app/ui", "/r/app/ui/widgets"]) {
            ($0 as NSString).lastPathComponent
        }
        let app = t.children[0]
        #expect(app.path == "/r/app" && app.isRepo)
        #expect(app.children.map(\.path) == ["/r/app/libs", "/r/app/ui"])
        #expect(!app.children[0].isRepo && app.children[0].children.map(\.path) == ["/r/app/libs/core"])
        #expect(app.children[1].isRepo && app.children[1].children.map(\.path) == ["/r/app/ui/widgets"])
    }

    @Test func submoduleEventReachesAllContainingRepos() {
        let repos = ["/r/app", "/r/app/ui", "/r/app/ui/widgets"]
        #expect(EventRouter.route("/r/app/ui/widgets/x.swift", repos: repos, roots: ["/r"], gitDirOwners: [:])
                == [.repo("/r/app", gitInternal: false), .repo("/r/app/ui", gitInternal: false), .repo("/r/app/ui/widgets", gitInternal: false)])
    }

    @Test func gitDirOwnersIncludesModuleDirs() {
        let (owners, unwatched) = EventRouter.gitDirOwners(
            commonDirs: ["/r/app": "/r/app/.git", "/r/app/ui": "/r/app/.git/modules/ui"], roots: ["/r"])
        #expect(owners == ["/r/app/.git/modules/ui": ["/r/app/ui"]] && unwatched.isEmpty)
    }

    @Test func moduleRefEventReloadsSubmoduleHistory() {
        let (owners, _) = EventRouter.gitDirOwners(
            commonDirs: ["/r/app": "/r/app/.git", "/r/app/ui": "/r/app/.git/modules/ui"], roots: ["/r"])
        #expect(EventRouter.route("/r/app/.git/modules/ui/refs/heads/main", repos: ["/r/app", "/r/app/ui"], roots: ["/r"], gitDirOwners: owners)
                == [.repo("/r/app/ui", gitInternal: true), .repo("/r/app", gitInternal: false)])
    }
}

extension SubmoduleTests {
    /// `git submodule update --init` / `deinit` / editing .gitmodules inside a repo change which repos exist there.
    @Test func submoduleCheckoutOrRemovalRescans() {
        func rescans(_ path: String, _ repos: [String]) -> Bool {
            EventRouter.route(path, repos: repos, roots: ["/r"], gitDirOwners: [:]).contains(.rescan(root: "/r"))
        }
        #expect(rescans("/r/app/libs/core/.git", ["/r/app"]))              // a submodule checked out
        #expect(rescans("/r/app/ui/.git", ["/r/app", "/r/app/ui"]))        // a known submodule's .git goes (deinit)
        #expect(rescans("/r/app/.gitmodules", ["/r/app"]))
        #expect(!rescans("/r/app/.git", ["/r/app"]))                       // a top-level repo's own .git: refresh only
        #expect(!rescans("/r/app/src/x.swift", ["/r/app"]))
    }
}
