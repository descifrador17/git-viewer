import Foundation

public struct TreeNode: Identifiable, Hashable, Sendable {
    public let path: String
    public let isRepo: Bool
    public var children: [TreeNode]
    public var id: String { path }

    public init(path: String, isRepo: Bool, children: [TreeNode]) {
        self.path = path
        self.isRepo = isRepo
        self.children = children
    }
}

public enum RepoTree {
    /// Mirrors the disk from `root` down to each repo. Folders without repos never appear.
    /// Siblings sort by `name` (the display name, so aliases sort too).
    public static func build(root: String, repos: [String], name: (String) -> String) -> TreeNode {
        func node(_ path: String, _ repos: [String]) -> TreeNode {
            if repos.contains(path) { return TreeNode(path: path, isRepo: true, children: []) }
            let groups = Dictionary(grouping: repos) { repo in
                repo.dropFirst(path.count + 1).split(separator: "/").first.map(String.init) ?? ""
            }
            let children = groups.map { node(path + "/" + $0.key, $0.value) }
                .sorted { name($0.path).localizedStandardCompare(name($1.path)) == .orderedAscending }
            return TreeNode(path: path, isRepo: false, children: children)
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
