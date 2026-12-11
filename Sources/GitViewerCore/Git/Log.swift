import Foundation

public struct RefLabel: Hashable, Sendable {
    public enum Kind: Sendable { case head, local, remote, tag }
    public let kind: Kind
    public let name: String
    public let isCurrent: Bool
}

public struct Commit: Identifiable, Hashable, Sendable {
    public let id: String
    public let parents: [String]
    public let authorName: String
    public let authorEmail: String
    public let date: Date
    public let refs: [RefLabel]
    public let subject: String

    /// The id of the virtual "Uncommitted changes" commit shown on top of History.
    public static let worktreeID = "WORKTREE"

    /// The working tree as a virtual commit whose parent is HEAD (none in an empty repo), so the graph draws its
    /// line down to HEAD wherever HEAD sits.
    public static func worktree(parent head: String?) -> Commit {
        Commit(id: worktreeID, parents: head.map { [$0] } ?? [], authorName: "", authorEmail: "", date: .now,
               refs: [], subject: "Uncommitted changes")
    }
}

public enum LogParser {
    /// Use with `--decorate=full` so local and remote branches can be told apart.
    public static let format = "%H%x00%P%x00%an%x00%ae%x00%at%x00%D%x00%s%x1e"

    public static func parse(_ text: String) -> [Commit] {
        records(text).compactMap { rec in
            let f = rec.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
            guard f.count >= 7 else { return nil }
            return Commit(
                id: f[0],
                parents: f[1].split(separator: " ").map(String.init),
                authorName: f[2],
                authorEmail: f[3],
                date: Date(timeIntervalSince1970: TimeInterval(f[4]) ?? 0),
                refs: parseDecorations(f[5]),
                subject: f[6])
        }
    }

    public static func parseDecorations(_ d: String) -> [RefLabel] {
        guard !d.isEmpty else { return [] }
        return d.components(separatedBy: ", ").compactMap { item in
            if item == "HEAD" { return RefLabel(kind: .head, name: "HEAD", isCurrent: true) }
            if item.hasPrefix("HEAD -> ") { return label(String(item.dropFirst(8)), current: true) }
            if item.hasPrefix("tag: ") { return label(String(item.dropFirst(5)), current: false) }
            return label(item, current: false)
        }
    }

    static func label(_ full: String, current: Bool) -> RefLabel? {
        for (prefix, kind) in [("refs/heads/", RefLabel.Kind.local), ("refs/remotes/", .remote), ("refs/tags/", .tag)]
        where full.hasPrefix(prefix) {
            return RefLabel(kind: kind, name: String(full.dropFirst(prefix.count)), isCurrent: current)
        }
        return nil   // refs/stash, notes, ...
    }

    /// Splits `%x1e`-terminated records, dropping the newline git puts between them.
    static func records(_ text: String) -> [Substring] {
        text.split(separator: "\u{1e}").map { $0.drop { $0 == "\n" } }.filter { !$0.isEmpty }
    }
}
