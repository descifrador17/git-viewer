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
