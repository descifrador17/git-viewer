import Foundation

public struct RefInfo: Identifiable, Hashable, Sendable {
    public enum Kind: Sendable { case local, remote, tag }
    public let kind: Kind
    public let fullName: String
    public let name: String
    /// Commit to show in History (annotated tags are peeled).
    public let target: String
    public let upstream: String?
    public let ahead: Int
    public let behind: Int
    public let gone: Bool
    public let date: Date
    public let subject: String
    public var id: String { fullName }
}

public enum RefParser {
    public static let format = "%(refname)%00%(objectname)%00%(*objectname)%00%(upstream:short)%00%(upstream:track,nobracket)%00%(creatordate:unix)%00%(subject)"

    public static func parse(_ text: String) -> [RefInfo] {
        text.split(separator: "\n").compactMap { line in
            let f = line.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
            guard f.count >= 7, let label = LogParser.label(f[0], current: false), label.kind != .head else { return nil }
            if label.kind == .remote && f[0].hasSuffix("/HEAD") { return nil }
            let kind: RefInfo.Kind = switch label.kind {
            case .remote: .remote
            case .tag: .tag
            default: .local
            }
            var ahead = 0, behind = 0, gone = false
            for part in f[4].components(separatedBy: ", ") {
                let words = part.split(separator: " ")
                switch words.first {
                case "ahead": ahead = words.dropFirst().first.flatMap { Int($0) } ?? 0
                case "behind": behind = words.dropFirst().first.flatMap { Int($0) } ?? 0
                case "gone": gone = true
                default: break
                }
            }
            return RefInfo(
                kind: kind, fullName: f[0], name: label.name, target: f[2].isEmpty ? f[1] : f[2],
                upstream: f[3].isEmpty ? nil : f[3], ahead: ahead, behind: behind, gone: gone,
                date: Date(timeIntervalSince1970: TimeInterval(f[5]) ?? 0), subject: f[6])
        }
    }
}

public struct Stash: Identifiable, Hashable, Sendable {
    public let index: Int
    public let sha: String
    /// [HEAD, index] or [HEAD, index, untracked]
    public let parents: [String]
    public let date: Date
    public let message: String
    public var id: String { sha }
    public var name: String { "stash@{\(index)}" }
}

public enum StashParser {
    public static let format = "%gd%x00%H%x00%P%x00%at%x00%gs%x1e"

    public static func parse(_ text: String) -> [Stash] {
        LogParser.records(text).compactMap { rec in
            let f = rec.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
            guard f.count >= 5,
                  let open = f[0].firstIndex(of: "{"), let close = f[0].lastIndex(of: "}"),
                  let index = Int(f[0][f[0].index(after: open)..<close]) else { return nil }
            return Stash(
                index: index, sha: f[1], parents: f[2].split(separator: " ").map(String.init),
                date: Date(timeIntervalSince1970: TimeInterval(f[3]) ?? 0), message: f[4])
        }
    }
}
