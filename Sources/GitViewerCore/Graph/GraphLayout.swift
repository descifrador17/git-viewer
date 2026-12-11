import Foundation

public struct GraphEdge: Hashable, Sendable {
    /// top: row top → node centre; bottom: node centre → row bottom.
    public enum Half: Sendable { case top, bottom }
    public let half: Half
    public let from: Int
    public let to: Int
    public let color: Int
}

public struct GraphRow: Hashable, Sendable {
    public let column: Int
    public let color: Int
    public let edges: [GraphEdge]
    /// Lanes used in this row.
    public let width: Int
}

/// Assigns commits (newest first) to lanes. State carries across `append` calls, so history can be paged.
public struct GraphLayout: Sendable {
    private var lanes: [String?] = []   // the sha each lane is waiting for
    private var colors: [Int] = []
    private var nextColor = 0

    public init() {}

    public mutating func append(_ commits: [Commit]) -> [GraphRow] {
        commits.map { place($0) }
    }

    private mutating func place(_ c: Commit) -> GraphRow {
        let before = lanes
        let matches = lanes.indices.filter { lanes[$0] == c.id }
        let col: Int
        if let first = matches.first {
            col = first
        } else {
            col = freeLane()
            colors[col] = newColor()
        }

        var edges = matches.map { GraphEdge(half: .top, from: $0, to: col, color: colors[$0]) }
        for j in before.indices where before[j] != nil && !matches.contains(j) {
            edges.append(GraphEdge(half: .top, from: j, to: j, color: colors[j]))
        }

        for i in matches.dropFirst() { lanes[i] = nil }
        lanes[col] = c.parents.first

        var opened: [Int] = []
        for p in c.parents.dropFirst() {
            let k: Int
            if let existing = lanes.firstIndex(of: p) {
                k = existing
            } else {
                k = freeLane()
                lanes[k] = p
                colors[k] = newColor()
                opened.append(k)
            }
            edges.append(GraphEdge(half: .bottom, from: col, to: k, color: colors[k]))
        }
        if lanes[col] != nil { edges.append(GraphEdge(half: .bottom, from: col, to: col, color: colors[col])) }
        for j in lanes.indices where lanes[j] != nil && j != col && !opened.contains(j) && j < before.count && before[j] != nil {
            edges.append(GraphEdge(half: .bottom, from: j, to: j, color: colors[j]))
        }

        let row = GraphRow(column: col, color: colors[col], edges: edges, width: max(before.count, lanes.count, col + 1))
        while lanes.last == .some(nil) {
            lanes.removeLast()
            colors.removeLast()
        }
        return row
    }

    /// First empty lane, or a new one on the right.
    private mutating func freeLane() -> Int {
        if let i = lanes.firstIndex(where: { $0 == nil }) { return i }
        lanes.append(nil)
        colors.append(0)
        return lanes.count - 1
    }

    private mutating func newColor() -> Int {
        defer { nextColor += 1 }
        return nextColor
    }
}
