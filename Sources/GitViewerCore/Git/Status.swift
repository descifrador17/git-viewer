import Foundation

public enum ChangeArea: String, Sendable { case conflicted, staged, unstaged, untracked, committed }

public struct FileChange: Identifiable, Hashable, Sendable {
    public let area: ChangeArea
    /// M A D R C T U ?
    public let kind: Character
    public let path: String
    public let origPath: String?
    public var isDirectory: Bool { path.hasSuffix("/") }
    public var id: String { "\(area.rawValue):\(path)" }
}

public struct BranchState: Hashable, Sendable {
    /// nil = detached
    public var head: String?
    /// nil = no commits yet
    public var oid: String?
    public var upstream: String?
    public var ahead = 0
    public var behind = 0
    /// Upstream configured but deleted on the remote (git omits ahead/behind then).
    public var upstreamGone = false
}

public struct RepoStatus: Hashable, Sendable {
    public var branch: BranchState
    public var changes: [FileChange]
    public var stashCount: Int
    /// Distinct paths across all areas: a file both staged and unstaged counts once.
    public var changedPathCount: Int { Set(changes.map(\.path)).count }
    public func changes(in area: ChangeArea) -> [FileChange] { changes.filter { $0.area == area } }
}

public enum StatusParser {
    /// Parses `git status --porcelain=v2 --branch --show-stash -z`.
    public static func parse(_ data: Data) -> RepoStatus {
        let fields = nulFields(data)
        var branch = BranchState()
        var stashCount = 0
        var sawAheadBehind = false
        var conflicted: [FileChange] = [], staged: [FileChange] = [], unstaged: [FileChange] = [], untracked: [FileChange] = []

        func add(_ xy: Substring, path: String, orig: String?) {
            let x = xy.first ?? ".", y = xy.dropFirst().first ?? "."
            if x != "." { staged.append(FileChange(area: .staged, kind: x, path: path, origPath: orig)) }
            if y != "." { unstaged.append(FileChange(area: .unstaged, kind: y, path: path, origPath: nil)) }
        }

        var i = 0
        while i < fields.count {
            let f = fields[i]
            i += 1
            if f.hasPrefix("# ") {
                let parts = f.split(separator: " ", maxSplits: 2)
                guard parts.count == 3 else { continue }
                let value = String(parts[2])
                switch parts[1] {
                case "branch.oid": branch.oid = value == "(initial)" ? nil : value
                case "branch.head": branch.head = value == "(detached)" ? nil : value
                case "branch.upstream": branch.upstream = value
                case "branch.ab":
                    sawAheadBehind = true
                    let ab = value.split(separator: " ")
                    branch.ahead = ab.first.flatMap { Int($0.dropFirst()) } ?? 0
                    branch.behind = ab.dropFirst().first.flatMap { Int($0.dropFirst()) } ?? 0
                case "stash": stashCount = Int(value) ?? 0
                default: break
                }
                continue
            }
            switch f.first {
            case "1":
                let p = f.split(separator: " ", maxSplits: 8, omittingEmptySubsequences: false)
                if p.count == 9 { add(p[1], path: String(p[8]), orig: nil) }
            case "2":
                let p = f.split(separator: " ", maxSplits: 9, omittingEmptySubsequences: false)
                let orig = i < fields.count ? fields[i] : nil
                i += 1
                if p.count == 10 { add(p[1], path: String(p[9]), orig: orig) }
            case "u":
                let p = f.split(separator: " ", maxSplits: 10, omittingEmptySubsequences: false)
                if p.count == 11 { conflicted.append(FileChange(area: .conflicted, kind: "U", path: String(p[10]), origPath: nil)) }
            case "?":
                untracked.append(FileChange(area: .untracked, kind: "?", path: String(f.dropFirst(2)), origPath: nil))
            default: break   // "!" ignored entries
            }
        }
        branch.upstreamGone = branch.upstream != nil && !sawAheadBehind
        return RepoStatus(branch: branch, changes: conflicted + staged + unstaged + untracked, stashCount: stashCount)
    }

    /// Parses `diff-tree -z --name-status` output: status token, then one path (two for R*/C*).
    public static func parseNameStatus(_ data: Data, area: ChangeArea) -> [FileChange] {
        let fields = nulFields(data)
        var out: [FileChange] = []
        var i = 0
        while i < fields.count {
            let token = fields[i]
            i += 1
            guard let kind = token.first, i < fields.count else { break }
            if kind == "R" || kind == "C", i + 1 < fields.count {
                out.append(FileChange(area: area, kind: kind, path: fields[i + 1], origPath: fields[i]))
                i += 2
            } else {
                out.append(FileChange(area: area, kind: kind, path: fields[i], origPath: nil))
                i += 1
            }
        }
        return out
    }

    static func nulFields(_ data: Data) -> [String] {
        data.split(separator: 0, omittingEmptySubsequences: false)
            .map { String(decoding: $0, as: UTF8.self) }
            .filter { !$0.isEmpty }
    }
}
