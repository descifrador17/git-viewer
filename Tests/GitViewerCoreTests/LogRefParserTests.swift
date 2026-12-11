import Foundation
import Testing
@testable import GitViewerCore

@Suite struct LogRefParserTests {
    @Test func parsesCommits() {
        let raw = "aaa\0bbb ccc\0Ann\0ann@x.com\01700000000\0HEAD -> refs/heads/main, refs/remotes/origin/main, tag: refs/tags/v1.0, refs/stash\0Merge branch 'x' 🎉\u{1e}\nbbb\0\0Bob\0bob@x.com\01700000001\0\0\u{1e}\n"
        let c = LogParser.parse(raw)
        #expect(c.count == 2)
        #expect(c[0].parents == ["bbb", "ccc"] && c[0].subject == "Merge branch 'x' 🎉")
        #expect(c[0].refs == [RefLabel(kind: .local, name: "main", isCurrent: true),
                              RefLabel(kind: .remote, name: "origin/main", isCurrent: false),
                              RefLabel(kind: .tag, name: "v1.0", isCurrent: false)])
        #expect(c[1].parents.isEmpty && c[1].refs.isEmpty && c[1].subject == "")
        #expect(c[1].date == Date(timeIntervalSince1970: 1700000001))
    }

    @Test func parsesDetachedDecorations() {
        #expect(LogParser.parseDecorations("HEAD, refs/heads/feature/x") ==
            [RefLabel(kind: .head, name: "HEAD", isCurrent: true), RefLabel(kind: .local, name: "feature/x", isCurrent: false)])
    }

    @Test func parsesRefs() {
        let raw = [
            "refs/heads/main\0aaa\0\0origin/main\0ahead 2, behind 3\01700000000\0one",
            "refs/heads/old\0bbb\0\0origin/old\0gone\01700000000\0two",
            "refs/remotes/origin/HEAD\0aaa\0\0\0\01700000000\0one",
            "refs/remotes/origin/main\0ccc\0\0\0\01700000000\0three",
            "refs/tags/v1\0ttt\0aaa\0\0\01700000000\0release"].joined(separator: "\n") + "\n"
        let r = RefParser.parse(raw)
        #expect(r.map(\.name) == ["main", "old", "origin/main", "v1"])
        #expect((r[0].ahead, r[0].behind, r[0].gone) == (2, 3, false) && r[1].gone)
        #expect(r[3].kind == .tag && r[3].target == "aaa")   // annotated tag → peeled commit
    }

    @Test func parsesStashes() {
        let s = StashParser.parse("stash@{0}\0sss\0p1 p2 p3\01700000000\0On main: wip\u{1e}\n")
        #expect(s == [Stash(index: 0, sha: "sss", parents: ["p1", "p2", "p3"], date: Date(timeIntervalSince1970: 1700000000), message: "On main: wip")])
    }
}
