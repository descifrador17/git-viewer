import AppKit
import GitViewerCore
import Observation

/// Tells the open repo to reload. `tick` makes repeated pulses for the same repo distinct.
struct DetailPulse: Equatable {
    let repo: String
    let gitChanged: Bool
    let tick: Int
}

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
    /// Skips unchanged writes: the sidebar's outline view re-sends the current selection while it reloads,
    /// and with @Observable even an equal write notifies observers mid-reload (NSTableView "reentrant operation").
    var selection: String? {
        get { storedSelection }
        set {
            guard newValue != storedSelection else { return }
            storedSelection = newValue
            settings.selection = newValue
        }
    }
    private var storedSelection: String?
    var collapsed: Set<String> { didSet { settings.collapsed = collapsed } }
    /// Pinned folders and repos sort to the top of their list (roots too).
    private(set) var pinned: Set<String> { didSet { settings.pinned = pinned; rebuildTrees() } }
    var filter = ""
    private(set) var renaming: String?
    var renameDraft = ""

    private(set) var detailPulse: DetailPulse?
    /// Advances every 30 s so relative times ("2 min ago") re-render without git calls.
    private(set) var clock = Date()

    private var repoLists: [String: [String]] = [:]   // root → repos
    private var watcher: FileWatcher?
    private var watchedPaths: [String] = []
    private var gitDirOwners: [String: [String]] = [:]   // shared or outside-root git dir → repos using it
    private var lastRefresh: [String: ContinuousClock.Instant] = [:]
    private var pendingRefresh: [String: Bool] = [:]        // repo → git internals changed (OR'd)
    private var pendingRescan: Set<String> = []
    private var pulseTick = 0
    private var repoSet: Set<String> = []
    private var aliasTick = 0                         // read by displayName so renames re-render

    init(settings: Settings = Settings()) {
        self.settings = settings
        collapsed = settings.collapsed
        pinned = settings.pinned
        roots = settings.roots.map { RootState(path: $0) }
        storedSelection = settings.selection
        Task { await initialLoad() }
        Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                self?.clock = Date()
            }
        }
    }

    func ago(_ date: Date) -> String {
        Self.relative.localizedString(for: date, relativeTo: max(clock, date))
    }

    private static let relative: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .full
        f.dateTimeStyle = .named   // "now", "yesterday"
        return f
    }()

    private func initialLoad() async {
        let start = ContinuousClock.now
        await withTaskGroup(of: Void.self) { group in
            for root in roots { group.addTask { await self.rescan(root.path) } }
        }
        updateWatcher()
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

    /// Where a new terminal starts and what its tab is called: the selected repo or folder, else home.
    func terminalTarget() -> (path: String, label: String) {
        guard let sel = selection, FileManager.default.fileExists(atPath: sel), let root = rootOf(sel) else {
            return (NSHomeDirectory(), "~")
        }
        return (sel, sel == root ? displayName(root) : aliasChain(from: root, to: sel).joined(separator: " / "))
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

    func endRename() { if renaming != nil { renaming = nil } }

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
        roots[j].tree = roots[j].isMissing ? nil : RepoTree.build(root: root, repos: repos, name: displayName, isPinned: pinned.contains)
        for gone in old.subtracting(repos) {
            summaries[gone] = nil
            errors[gone] = nil
        }
        // Only judge selections under this root: others may not be scanned yet.
        if let s = selection, rootOf(s) == root, node(at: s) == nil { selection = nil }
        await refreshSummaries(repos.filter { summaries[$0] == nil })
    }

    func refreshSummary(_ repo: String) async {
        await refreshSummaries([repo])
    }

    /// Reads summaries concurrently, then applies them in ONE state change: every sidebar row depends on
    /// `summaries`, so applying 150 results one by one re-renders the whole tree 150 times.
    func refreshSummaries(_ repos: [String]) async {
        guard !repos.isEmpty else { return }
        let runner = runner
        let results = await withTaskGroup(of: (String, Result<RepoSummary, Error>).self) { group in
            for repo in repos {
                group.addTask {
                    do { return (repo, .success(try await RepoReader(path: repo, runner: runner).summary())) }
                    catch { return (repo, .failure(error)) }
                }
            }
            var out: [(String, Result<RepoSummary, Error>)] = []
            for await r in group { out.append(r) }
            return out
        }
        var newSummaries = summaries, newErrors = errors
        var vanishedRoots = Set<String>()
        for (repo, result) in results {
            switch result {
            case .success(let summary):
                newSummaries[repo] = summary
                newErrors[repo] = nil
            case .failure(let error):
                if !FileManager.default.fileExists(atPath: repo), let root = rootOf(repo) {
                    vanishedRoots.insert(root)   // deleted on disk: a rescan drops it
                } else {
                    newErrors[repo] = Self.describe(error)
                }
            }
        }
        summaries = newSummaries
        errors = newErrors
        for root in vanishedRoots { await rescan(root) }
    }

    /// Re-reads every summary (⌘R, app activation, dropped FSEvents) and reloads the open repo.
    func refreshAll() async {
        clock = Date()
        await refreshSummaries(Array(repoSet))
        if let s = selection, isRepo(s) { pulse(s, gitChanged: true) }
        updateWatcher()
    }

    // MARK: Live updates

    /// One FSEvents stream over the roots plus worktree git dirs that live outside them.
    private func updateWatcher() {
        let rootPaths = roots.map(\.path)
        let (owners, unwatched) = EventRouter.gitDirOwners(commonDirs: summaries.mapValues(\.gitCommonDir), roots: rootPaths)
        gitDirOwners = owners
        let paths = (rootPaths + unwatched).sorted()
        guard paths != watchedPaths else { return }
        watchedPaths = paths
        watcher?.stop()
        watcher = FileWatcher(paths: paths) { [weak self] events in
            Task { @MainActor in self?.handle(events) }
        }
        watcher?.start()
    }

    private func handle(_ events: [FileEvent]) {
        if events.contains(where: \.mustScanSubDirs) {   // FSEvents dropped detail: re-read everything
            roots.forEach { scheduleRescan($0.path) }
            Task { await refreshAll() }
            return
        }
        // ponytail: linear scan of repos per event; fine for hundreds of repos, index by path prefix if it shows in profiles
        let repos = Array(repoSet), rootPaths = roots.map(\.path)
        var actions = Set<WatchAction>()
        for e in events {
            actions.formUnion(EventRouter.route(e.path, repos: repos, roots: rootPaths, gitDirOwners: gitDirOwners))
        }
        for a in actions {
            switch a {
            case .repo(let r, let gitInternal): scheduleRefresh(r, gitInternal: gitInternal)
            case .rescan(let root): scheduleRescan(root)
            }
        }
    }

    /// Trailing 0.5 s debounce, at most one refresh per repo every 2 s while events keep coming.
    private func scheduleRefresh(_ repo: String, gitInternal: Bool) {
        if let pending = pendingRefresh[repo] {
            pendingRefresh[repo] = pending || gitInternal
            return
        }
        pendingRefresh[repo] = gitInternal
        let elapsed = lastRefresh[repo].map { ContinuousClock.now - $0 } ?? .seconds(60)
        let delay = max(.milliseconds(500), .seconds(2) - elapsed)
        Task {
            try? await Task.sleep(for: delay)
            let gitChanged = pendingRefresh.removeValue(forKey: repo) ?? false
            lastRefresh[repo] = .now
            await refreshSummary(repo)
            if repo == selection { pulse(repo, gitChanged: gitChanged) }
        }
    }

    private func scheduleRescan(_ root: String) {
        guard pendingRescan.insert(root).inserted else { return }
        Task {
            try? await Task.sleep(for: .seconds(2))
            pendingRescan.remove(root)
            await rescan(root)
            updateWatcher()
        }
    }

    private func pulse(_ repo: String, gitChanged: Bool) {
        pulseTick += 1
        detailPulse = DetailPulse(repo: repo, gitChanged: gitChanged, tick: pulseTick)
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
        func walk(_ n: TreeNode) -> [String] { (n.isRepo ? [n.path] : []) + n.children.flatMap(walk) }   // submodules too
        return walk(n)
    }

    func isPinned(_ path: String) -> Bool { pinned.contains(path) }

    func togglePin(_ path: String) {
        if pinned.contains(path) { pinned.remove(path) } else { pinned.insert(path) }
    }

    var visibleRoots: [RootState] {
        let q = filter.trimmingCharacters(in: .whitespaces)
        let roots = roots.filter { pinned.contains($0.path) } + roots.filter { !pinned.contains($0.path) }   // pinned first, else as added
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
            roots[i].tree = RepoTree.build(root: roots[i].path, repos: repoLists[roots[i].path] ?? [], name: displayName,
                                           isPinned: pinned.contains)
        }
    }
}
