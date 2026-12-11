import Foundation

public enum WatchAction: Hashable, Sendable {
    case repo(String, gitInternal: Bool), rescan(root: String)
}

/// Decides what a changed path means: refresh one repo, rescan a root for added/removed repos, or nothing.
public enum EventRouter {
    public static func route(_ path: String, repos: [String], roots: [String], gitDirOwners: [String: [String]]) -> Set<WatchAction> {
        func under(_ base: String) -> Bool { path == base || path.hasPrefix(base + "/") }

        var actions = Set<WatchAction>()
        // Git dirs owned elsewhere: worktrees, submodules (parent/.git/modules/<name>), dirs outside the roots.
        for (dir, owners) in gitDirOwners where under(dir) {
            let history = changesHistory(path.dropFirst(dir.count + 1))
            for owner in owners { actions.insert(.repo(owner, gitInternal: history)) }
        }
        // Every repo containing the path: submodules nest, and a change in one also changes its parent's status.
        for repo in repos where under(repo) {
            let rest = path.dropFirst(repo.count)
            actions.insert(.repo(repo, gitInternal: rest == "/.git" || (rest.hasPrefix("/.git/") && changesHistory(rest.dropFirst(6)))))
        }
        let root = roots.filter(under).max(by: { $0.count < $1.count })
        // A submodule checked out, removed or (un)listed: the repos inside this repo changed.
        let name = path.split(separator: "/").last
        let parent = (path as NSString).deletingLastPathComponent
        if let root, name == ".gitmodules" || (name == ".git" && repos.contains { parent.hasPrefix($0 + "/") }) {
            actions.insert(.rescan(root: root))
        }
        if !actions.isEmpty { return actions }
        guard let root else { return [] }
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

    /// Git dirs whose events must reach a repo other than the one whose folder they sit in: shared by several repos
    /// (a main repo and its worktrees), living away from `<repo>/.git` (submodules: `parent/.git/modules/<name>`),
    /// or outside every root (which the root watch doesn't cover, so they're `unwatched`).
    /// `commonDirs` maps repo → its git common dir.
    public static func gitDirOwners(commonDirs: [String: String], roots: [String]) -> (owners: [String: [String]], unwatched: [String]) {
        func inRoots(_ dir: String) -> Bool { roots.contains { dir == $0 || dir.hasPrefix($0 + "/") } }
        let all = Dictionary(grouping: commonDirs.keys, by: { commonDirs[$0]! }).mapValues { $0.sorted() }
        // shared, outside the roots, or not at <repo>/.git (a submodule's or worktree's git dir lives elsewhere)
        let owners = all.filter { dir, repos in repos.count > 1 || !inRoots(dir) || repos.contains { dir != $0 + "/.git" } }
        return (owners, owners.keys.filter { !inRoots($0) }.sorted())
    }
}
