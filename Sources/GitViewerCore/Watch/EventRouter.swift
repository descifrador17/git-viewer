import Foundation

public enum WatchAction: Hashable, Sendable {
    case repo(String, gitInternal: Bool), rescan(root: String)
}

/// Decides what a changed path means: refresh one repo, rescan a root for added/removed repos, or nothing.
public enum EventRouter {
    public static func route(_ path: String, repos: [String], roots: [String], gitDirOwners: [String: [String]]) -> Set<WatchAction> {
        func under(_ base: String) -> Bool { path == base || path.hasPrefix(base + "/") }

        for (dir, owners) in gitDirOwners where under(dir) {
            let history = changesHistory(path.dropFirst(dir.count + 1))
            return Set(owners.map { .repo($0, gitInternal: history) })
        }
        if let repo = repos.first(where: under) {   // repos never nest, so at most one matches
            let rest = path.dropFirst(repo.count)
            return [.repo(repo, gitInternal: rest == "/.git" || (rest.hasPrefix("/.git/") && changesHistory(rest.dropFirst(6))))]
        }
        guard let root = roots.filter(under).max(by: { $0.count < $1.count }) else { return [] }
        let inside = path.dropFirst(root.count).split(separator: "/")
        if inside.contains(where: { RepoScanner.skipNames.contains(String($0)) }) { return [] }
        return [.rescan(root: root)]
    }

    /// Paths inside a git dir that change what History, Branches or Stashes show. Anything else there
    /// (the index after `git add`, objects, lock files) only affects the working-copy status.
    static func changesHistory(_ inGitDir: Substring) -> Bool {
        var rel = inGitDir
        if rel.hasPrefix("worktrees/") {   // a linked worktree's own HEAD/logs live in worktrees/<name>/
            rel = rel.dropFirst("worktrees/".count).drop { $0 != "/" }.dropFirst()
        }
        return rel == "HEAD" || rel == "packed-refs" || rel == "FETCH_HEAD" || rel.hasPrefix("refs/") || rel.hasPrefix("logs/")
    }

    /// Git dirs whose events must reach more than the repo they sit in: ones shared by several repos (a main repo
    /// and its worktrees) and ones outside every root (which the root watch doesn't cover, so they're `unwatched`).
    /// `commonDirs` maps repo → its git common dir.
    public static func gitDirOwners(commonDirs: [String: String], roots: [String]) -> (owners: [String: [String]], unwatched: [String]) {
        func inRoots(_ dir: String) -> Bool { roots.contains { dir == $0 || dir.hasPrefix($0 + "/") } }
        let all = Dictionary(grouping: commonDirs.keys, by: { commonDirs[$0]! }).mapValues { $0.sorted() }
        let owners = all.filter { $0.value.count > 1 || !inRoots($0.key) }
        return (owners, owners.keys.filter { !inRoots($0) }.sorted())
    }
}
