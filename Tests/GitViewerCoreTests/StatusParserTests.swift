import Foundation
import Testing
@testable import GitViewerCore

@Suite struct StatusParserTests {
    static func z(_ parts: [String]) -> Data { Data((parts.joined(separator: "\0") + "\0").utf8) }

    @Test func parsesFullStatus() {
        let s = StatusParser.parse(Self.z([
            "# branch.oid 1111111111111111111111111111111111111111", "# branch.head feature/x",
            "# branch.upstream origin/feature/x", "# branch.ab +2 -3", "# stash 2",
            "1 M. N... 100644 100644 100644 aaa bbb src/a.swift",
            "1 MM N... 100644 100644 100644 aaa bbb dir with space/naïve (1).txt",
            "1 .D N... 100644 100644 000000 aaa aaa gone.md",
            "2 R. N... 100644 100644 100644 aaa bbb R100 new.swift", "old.swift",
            "u UU N... 100644 100644 100644 100644 aaa bbb ccc conflict.txt",
            "? scratch.http", "? tmp/"]))
        #expect(s.branch == BranchState(head: "feature/x", oid: "1111111111111111111111111111111111111111", upstream: "origin/feature/x", ahead: 2, behind: 3))
        #expect(s.stashCount == 2)
        #expect(s.changes(in: .staged).map(\.path) == ["src/a.swift", "dir with space/naïve (1).txt", "new.swift"])
        #expect(s.changes(in: .staged).last?.origPath == "old.swift")
        #expect(s.changes(in: .unstaged).map { "\($0.kind)\($0.path)" } == ["Mdir with space/naïve (1).txt", "Dgone.md"])
        #expect(s.changes(in: .conflicted).map(\.path) == ["conflict.txt"])
        #expect(s.changes(in: .untracked).map(\.isDirectory) == [false, true])
        #expect(s.changedPathCount == 7)
    }

    @Test func parsesInitialDetached() {
        let s = StatusParser.parse(Self.z(["# branch.oid (initial)", "# branch.head (detached)"]))
        #expect(s.branch.oid == nil && s.branch.head == nil && s.changes.isEmpty && s.stashCount == 0)
    }

    @Test func parsesNameStatus() {
        let c = StatusParser.parseNameStatus(Self.z(["M", "a.swift", "R087", "old b.txt", "new b.txt", "A", "c"]), area: .committed)
        #expect(c.map { "\($0.kind)|\($0.origPath ?? "")|\($0.path)" } == ["M||a.swift", "R|old b.txt|new b.txt", "A||c"])
    }
}

extension StatusParserTests {
    @Test func upstreamGoneWhenNoAheadBehind() {
        let gone = StatusParser.parse(Self.z(["# branch.oid 1111111111111111111111111111111111111111", "# branch.head old", "# branch.upstream origin/old"]))
        #expect(gone.branch.upstreamGone)
        let fine = StatusParser.parse(Self.z(["# branch.head main", "# branch.upstream origin/main", "# branch.ab +0 -0"]))
        #expect(!fine.branch.upstreamGone)
        #expect(!StatusParser.parse(Self.z(["# branch.head main"])).branch.upstreamGone)
    }
}
