import Foundation
import Testing
@testable import GitViewerCore

@Suite struct GraphLayoutTests {
    func c(_ id: String, _ p: String...) -> Commit {
        Commit(id: id, parents: p, authorName: "", authorEmail: "", date: .now, refs: [], subject: id)
    }

    @Test func linear() {
        var g = GraphLayout()
        let r = g.append([c("A", "B"), c("B", "C"), c("C")])
        #expect(r.map(\.column) == [0, 0, 0])
        #expect(r[2].edges == [GraphEdge(half: .top, from: 0, to: 0, color: r[2].color)])   // root: no bottom edge
    }

    @Test func branchAndMerge() {
        var g = GraphLayout()
        let r = g.append([c("M", "A", "B"), c("A", "O"), c("B", "O"), c("O")])
        #expect(r.map(\.column) == [0, 0, 1, 0])
        #expect(r[0].edges.contains { $0.half == .bottom && $0.from == 0 && $0.to == 1 })
        #expect(r[1].edges.contains { $0.half == .top && $0.from == 1 && $0.to == 1 })     // B's lane passes A
        #expect(r[3].edges.contains { $0.half == .top && $0.from == 1 && $0.to == 0 })     // lanes converge on O
    }

    @Test func octopus() {
        var g = GraphLayout()
        let r = g.append([c("M", "A", "B", "C"), c("A"), c("B"), c("C")])
        #expect(r.map(\.column) == [0, 0, 1, 2])
        #expect(Set(r[0].edges.filter { $0.half == .bottom }.map(\.to)) == [0, 1, 2])
    }

    @Test func pagingMatchesSingleBatch() {
        let all = [c("M", "A", "B"), c("A", "O"), c("B", "O"), c("O")]
        var one = GraphLayout(), two = GraphLayout()
        let whole = one.append(all)
        let paged = two.append(Array(all[0..<2])) + two.append(Array(all[2...]))
        #expect(whole == paged)
    }
}
