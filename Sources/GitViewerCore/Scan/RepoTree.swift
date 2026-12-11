import Foundation

public struct TreeNode: Identifiable, Hashable, Sendable {
    public let path: String
    public let isRepo: Bool
    public var children: [TreeNode]
    public var id: String { path }
}

public enum RepoTree {
    /// Mirrors the disk from `root` down to each repo. Folders without repos never appear. A repo can have
    /// children too: its submodules (with any folders between). Siblings sort pinned first, then by `name`
    /// (display name, so aliases sort).
    public static func build(root: String, repos: [String], name: (String) -> String,
                             isPinned: (String) -> Bool = { _ in false }) -> TreeNode {
        func node(_ path: String, _ repos: [String]) -> TreeNode {
            let below = repos.filter { $0.hasPrefix(path + "/") }
            let groups = Dictionary(grouping: below) { repo in
                repo.dropFirst(path.count + 1).split(separator: "/").first.map(String.init) ?? ""
            }
            let children = groups.map { node(path + "/" + $0.key, $0.value) }
                .sorted { a, b in
                    let (pa, pb) = (isPinned(a.path), isPinned(b.path))
                    return pa != pb ? pa : name(a.path).localizedStandardCompare(name(b.path)) == .orderedAscending
                }
            return TreeNode(path: path, isRepo: repos.contains(path), children: children)
        }
        return node(root, repos.filter { $0 == root || $0.hasPrefix(root + "/") })
    }

    /// Keeps nodes that match, with their whole subtree, plus the ancestors of matches.
    public static func filter(_ n: TreeNode, matches: (String) -> Bool) -> TreeNode? {
        if matches(n.path) { return n }
        let kids = n.children.compactMap { filter($0, matches: matches) }
        return kids.isEmpty ? nil : TreeNode(path: n.path, isRepo: n.isRepo, children: kids)
    }
}
