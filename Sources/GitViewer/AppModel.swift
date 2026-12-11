import AppKit
import GitViewerCore
import Observation

struct RootState: Identifiable {
    let path: String
    var tree: TreeNode?
    var isScanning = false
    var isMissing = false
    var id: String { path }
}

/// Sidebar state: roots, their repo trees, per-repo summaries, selection, aliases.
@MainActor @Observable
final class AppModel {
    let settings: Settings
    let runner = GitRunner()
    private(set) var roots: [RootState] = []
    private(set) var summaries: [String: RepoSummary] = [:]
    private(set) var errors: [String: String] = [:]
    var selection: String? { didSet { settings.selection = selection } }
    var collapsed: Set<String> { didSet { settings.collapsed = collapsed } }
    var filter = ""
    private(set) var renaming: String?
    var renameDraft = ""

    private var repoLists: [String: [String]] = [:]   // root → repos
    private var repoSet: Set<String> = []
    private var aliasTick = 0                         // read by displayName so renames re-render

    init(settings: Settings = Settings()) {
        self.settings = settings
        collapsed = settings.collapsed
        roots = settings.roots.map { RootState(path: $0) }
        selection = settings.selection
        Task { await initialLoad() }
    }

    private func initialLoad() async {
        let start = ContinuousClock.now
        await withTaskGroup(of: Void.self) { group in
            for root in roots { group.addTask { await self.rescan(root.path) } }
        }
        let elapsed = ContinuousClock.now - start
        FileHandle.standardError.write(Data("initial load: \(repoSet.count) repos in \(elapsed.formatted(.units(allowed: [.seconds], fractionalPart: .show(length: 2))))\n".utf8))
    }

    // MARK: Names

    func realName(_ path: String) -> String { (path as NSString).lastPathComponent }

    func displayName(_ path: String) -> String {
        _ = aliasTick
        return settings.alias(for: path) ?? realName(path)
    }

    /// Display names from just below `ancestor` down to `path`, e.g. ["Notify work", "backend"].
    func aliasChain(from ancestor: String, to path: String) -> [String] {
        var names: [String] = []
        var p = path
        while p.count > ancestor.count, p.hasPrefix(ancestor) {
            names.insert(displayName(p), at: 0)
            p = (p as NSString).deletingLastPathComponent
        }
        return names
    }

    /// Where a repo sits, by display names: "Clients / Notify work".
    func location(of path: String) -> String {
        guard let root = rootOf(path) else { return "" }
        return ([displayName(root)] + aliasChain(from: root, to: path).dropLast()).joined(separator: " / ")
    }

    func hasAlias(_ path: String) -> Bool {
        _ = aliasTick
        return settings.alias(for: path) != nil
    }

    /// Fills the draft before the dialog appears, so it opens showing the current name.
    func beginRename(_ path: String) {
        renameDraft = displayName(path)
        renaming = path
    }

    func endRename() { renaming = nil }

    func rename(_ path: String, to alias: String?) {
        settings.setAlias(alias, for: path)
        aliasTick += 1
        renaming = nil
        rebuildTrees()
    }

    // MARK: Roots

    func presentAddFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        panel.message = "Choose folders to look for git repositories in."
        guard panel.runModal() == .OK else { return }
        panel.urls.forEach(addRoot)
    }

    func addRoot(_ url: URL) {
        let path = canonicalPath(url)
        guard !roots.contains(where: { $0.path == path }) else { return }
        roots.append(RootState(path: path))
        settings.roots = roots.map(\.path)
        Task { await rescan(path) }
    }

    func removeRoot(_ path: String) {
        for repo in repoLists[path] ?? [] {
            summaries[repo] = nil
            errors[repo] = nil
        }
        roots.removeAll { $0.path == path }
        repoLists[path] = nil
        repoSet = Set(repoLists.values.joined())
        settings.roots = roots.map(\.path)
        if let s = selection, s == path || s.hasPrefix(path + "/") { selection = nil }
    }

    func rescan(_ root: String) async {
        guard let i = roots.firstIndex(where: { $0.path == root }) else { return }
        roots[i].isScanning = true
        let repos = await Task.detached { RepoScanner.findRepos(in: root) }.value
        guard let j = roots.firstIndex(where: { $0.path == root }) else { return }   // removed meanwhile
        let old = Set(repoLists[root] ?? [])
        repoLists[root] = repos
        repoSet = Set(repoLists.values.joined())
        roots[j].isMissing = !FileManager.default.fileExists(atPath: root)
        roots[j].isScanning = false
        roots[j].tree = roots[j].isMissing ? nil : RepoTree.build(root: root, repos: repos, name: displayName)
        for gone in old.subtracting(repos) {
            summaries[gone] = nil
            errors[gone] = nil
        }
        // Only judge selections under this root: others may not be scanned yet.
        if let s = selection, rootOf(s) == root, node(at: s) == nil { selection = nil }
        await withTaskGroup(of: Void.self) { group in
            for repo in repos where summaries[repo] == nil { group.addTask { await self.refreshSummary(repo) } }
        }
    }

    func refreshSummary(_ repo: String) async {
        do {
            summaries[repo] = try await RepoReader(path: repo, runner: runner).summary()
            errors[repo] = nil
        } catch {
            if !FileManager.default.fileExists(atPath: repo), let root = rootOf(repo) {
                await rescan(root)
                return
            }
            errors[repo] = Self.describe(error)
        }
    }

    func refreshAll() async {
        await withTaskGroup(of: Void.self) { group in
            for repo in repoSet { group.addTask { await self.refreshSummary(repo) } }
        }
    }

    static func describe(_ error: Error) -> String {
        switch error as? GitError {
        case .failed(_, let stderr): stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        case .timedOut: "git took longer than 15 seconds."
        case .launch(let msg): "Couldn't run git: \(msg)"
        case .notAllowed(let cmd): "Blocked a non-read-only git command: \(cmd)"
        case nil: error.localizedDescription
        }
    }

    // MARK: Tree queries

    func isRepo(_ path: String) -> Bool { repoSet.contains(path) }

    func isRoot(_ path: String) -> Bool { roots.contains { $0.path == path } }

    func rootOf(_ path: String) -> String? {
        roots.map(\.path).filter { path == $0 || path.hasPrefix($0 + "/") }.max { $0.count < $1.count }
    }

    func node(at path: String) -> TreeNode? {
        func find(_ n: TreeNode) -> TreeNode? {
            if n.path == path { return n }
            guard path.hasPrefix(n.path + "/") else { return nil }
            return n.children.lazy.compactMap(find).first
        }
        return roots.lazy.compactMap { $0.tree.flatMap(find) }.first
    }

    /// Repos under a folder, in sidebar order.
    func repos(under folder: String) -> [String] {
        guard let n = node(at: folder) else { return [] }
        func walk(_ n: TreeNode) -> [String] { n.isRepo ? [n.path] : n.children.flatMap(walk) }
        return walk(n)
    }

    var visibleRoots: [RootState] {
        let q = filter.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return roots }
        return roots.compactMap { root in
            guard let tree = root.tree,
                  let kept = RepoTree.filter(tree, matches: { [self] p in
                      displayName(p).localizedCaseInsensitiveContains(q) || realName(p).localizedCaseInsensitiveContains(q)
                  }) else { return nil }
            var r = root
            r.tree = kept
            return r
        }
    }

    private func rebuildTrees() {
        for i in roots.indices where roots[i].tree != nil {
            roots[i].tree = RepoTree.build(root: roots[i].path, repos: repoLists[roots[i].path] ?? [], name: displayName)
        }
    }
}
