import Foundation
import Testing
@testable import GitViewerCore

@Suite struct DiffParserTests {
    func d(_ s: String) -> Data { Data(s.utf8) }

    @Test func numbersLines() {
        let f = DiffParser.parse(d("diff --git a/f b/f\nindex 1..2 100644\n--- a/f\n+++ b/f\n@@ -1,3 +1,3 @@ ctx\n one\n-two\n+TWO\n three\n\\ No newline at end of file\n"))
        guard case .hunks(let h) = f else { Issue.record("\(f)"); return }
        #expect(h[0].header == "@@ -1,3 +1,3 @@ ctx")
        #expect(h[0].lines.map { "\($0.kind)|\($0.oldNo ?? 0)|\($0.newNo ?? 0)|\($0.text)" } ==
            ["context|1|1|one", "del|2|0|two", "add|0|2|TWO", "context|3|3|three", "meta|0|0|\\ No newline at end of file"])
    }

    @Test func countlessHeader() {
        guard case .hunks(let h) = DiffParser.parse(d("@@ -0,0 +1 @@\n+x\n")) else { Issue.record(); return }
        #expect(h[0].lines == [DiffLine(kind: .add, text: "x", oldNo: nil, newNo: 1)])
    }

    @Test func binary() { #expect(DiffParser.parse(d("diff --git a/x.png b/x.png\nBinary files a/x.png and b/x.png differ\n")) == .binary) }
    @Test func modeOnly() { #expect(DiffParser.parse(d("diff --git a/s b/s\nold mode 100644\nnew mode 100755\n")) == .notice("File mode changed 100644 → 100755")) }
    @Test func emptyNewFile() { #expect(DiffParser.parse(d("diff --git a/e b/e\nnew file mode 100644\nindex 0000000..e69de29\n")) == .notice("Empty file")) }
    @Test func nothing() { #expect(DiffParser.parse(Data()) == .notice("No changes")) }

    @Test func tooLarge() {
        let big = "@@ -0,0 +1,6000 @@\n" + String(repeating: "+x\n", count: 6000)
        #expect(DiffParser.parse(d(big)) == .tooLarge(lines: 6001, bytes: big.utf8.count))
        if case .hunks = DiffParser.parse(d(big), force: true) {} else { Issue.record("force should parse") }
    }
}
