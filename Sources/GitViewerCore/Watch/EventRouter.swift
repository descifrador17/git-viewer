import Foundation

public enum WatchAction: Hashable, Sendable {
    case repo(String, gitInternal: Bool), rescan(root: String)
}

/// Decides what a changed path means: refresh one repo, rescan a root for added/removed repos, or nothing.
public enum EventRouter {
    public static func route(_ path: String, repos: [String], roots: [String], externalGitDirs: [String: [String]]) -> Set<WatchAction> {
        func under(_ base: String) -> Bool { path == base || path.hasPrefix(base + "/") }

        for (dir, owners) in externalGitDirs where under(dir) {
            return Set(owners.map { .repo($0, gitInternal: true) })
        }
        if let repo = repos.first(where: under) {   // repos never nest, so at most one matches
            let rest = path.dropFirst(repo.count)
            return [.repo(repo, gitInternal: rest == "/.git" || rest.hasPrefix("/.git/"))]
        }
        guard let root = roots.filter(under).max(by: { $0.count < $1.count }) else { return [] }
        let inside = path.dropFirst(root.count).split(separator: "/")
        if inside.contains(where: { RepoScanner.skipNames.contains(String($0)) }) { return [] }
        return [.rescan(root: root)]
    }
}
