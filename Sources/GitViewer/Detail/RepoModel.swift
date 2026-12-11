import GitViewerCore
import Observation
import SwiftUI

enum RepoTab: String, CaseIterable, Identifiable {
    case history = "History", changes = "Changes", branches = "Branches", stashes = "Stashes"
    var id: Self { self }
}

extension FocusedValues {
    @Entry var repoTab: Binding<RepoTab>?
}

/// State for the repo open in the detail pane. One per repo (the view is keyed by path).
@MainActor @Observable
final class RepoModel {
    let path: String
    let reader: RepoReader
    var tab: RepoTab = .history

    // Changes
    private(set) var status: RepoStatus?
    var selectedChange: FileChange.ID?
    private(set) var untrackedListing: [String]?

    // History
    var currentBranchOnly = false
    var showRemoteBranches = true
    private var refScope: String?            // a jump from Branches shows that commit's history
    private(set) var jumpedRef: String?      // its name, for the "Showing history of …" note
    private(set) var commits: [Commit] = []
    private(set) var graph: [GraphRow] = []
    private(set) var worktreeRow: GraphRow?   // "Uncommitted changes" on top of the graph, when there are any
    private(set) var historyLoaded = false
    var historyFilter = ""
    var selectedCommit: Commit.ID?
    private(set) var commitMessage = ""
    private(set) var commitFiles: [FileChange] = []
    var selectedCommitFile: FileChange.ID?
    private var layout = GraphLayout()
    private var historyDone = false
    private var loadingMore = false
    private var historyGen = 0

    // Branches & stashes
    private(set) var refs: [RefInfo] = []
    private(set) var refsLoaded = false
    private(set) var stashes: [Stash] = []
    private(set) var stashesLoaded = false
    var selectedStash: Stash.ID?
    private(set) var stashFiles: [StashFile] = []
    var selectedStashFile: StashFile.ID?

    // One diff per tab, so switching tabs keeps each tab's selection and diff.
    private(set) var diffs: [RepoTab: FileDiff] = [:]
    private var diffTargets: [RepoTab: DiffTarget] = [:]

    init(path: String, reader: RepoReader) {
        self.path = path
        self.reader = reader
    }

    func reload(gitChanged: Bool) async {
        if let s = try? await reader.status() {
            status = s
            if let sel = selectedChange, !s.changes.contains(where: { $0.id == sel }) { selectedChange = nil }
        }
        await loadSelectedChange()
        // Commits moved, or the uncommitted row must appear or go: rebuild the graph (it sits in the layout).
        if historyLoaded && (gitChanged || wantsWorktreeRow != (worktreeRow != nil)) { await resetHistory() }
        if gitChanged && refsLoaded { await loadRefs() }
        if gitChanged && stashesLoaded { await loadStashes() }
    }

    var selectedFileChange: FileChange? {
        status?.changes.first { $0.id == selectedChange }
    }

    func loadSelectedChange(force: Bool = false) async {
        guard let c = selectedFileChange else {
            untrackedListing = nil
            await showDiff(nil, in: .changes)
            return
        }
        if c.area == .untracked && c.isDirectory {
            await showDiff(nil, in: .changes)
            let files = (try? await reader.untrackedFiles(in: c.path)) ?? []
            if selectedChange == c.id { untrackedListing = files }
            return
        }
        untrackedListing = nil
        let target: DiffTarget = switch c.area {
        case .conflicted: .conflicted(c.path)
        case .staged: .staged(path: c.path, orig: c.origPath)
        case .untracked: .untracked(c.path)
        default: .unstaged(c.path)
        }
        await showDiff(target, in: .changes, force: force)
    }

    func showDiff(_ target: DiffTarget?, in tab: RepoTab, force: Bool = false) async {
        diffTargets[tab] = target
        guard let target else { diffs[tab] = nil; return }
        let result: FileDiff
        do { result = try await reader.diff(target, force: force) } catch { result = .notice(AppModel.describe(error)) }
        guard diffTargets[tab] == target else { return }   // a newer selection replaced this request
        diffs[tab] = result
    }

    func showDiffAnyway(in tab: RepoTab) async {
        if let t = diffTargets[tab] { await showDiff(t, in: tab, force: true) }
    }

    // MARK: History

    var scope: HistoryScope {
        if let r = refScope { return .ref(r) }
        return currentBranchOnly ? .currentBranch : .all(includeRemotes: showRemoteBranches)
    }

    /// Toggles changed: drop any jump scope and start over.
    func scopeChanged() async {
        refScope = nil
        jumpedRef = nil
        await resetHistory()
    }

    /// Uncommitted changes go on top of the full history only: a jump to another ref may not contain HEAD.
    private var wantsWorktreeRow: Bool { refScope == nil && status?.changes.isEmpty == false }

    func isListed(_ id: Commit.ID) -> Bool {
        id == Commit.worktreeID ? worktreeRow != nil : commits.contains { $0.id == id }
    }

    /// Loads the first page and swaps it in at once (never empties the table in between).
    func resetHistory() async {
        historyGen += 1
        let gen = historyGen
        loadingMore = true
        let page = (try? await reader.history(scope: scope, skip: 0)) ?? []
        guard gen == historyGen else { return }   // a newer reset owns the state now
        var fresh = GraphLayout()
        let wt = wantsWorktreeRow ? [Commit.worktree(parent: status?.branch.oid)] : []
        let rows = fresh.append(wt + page)   // laid out first, so its line runs down to HEAD
        layout = fresh
        commits = page
        worktreeRow = wt.isEmpty ? nil : rows[0]
        graph = Array(rows.dropFirst(wt.count))
        historyDone = page.count < 500
        loadingMore = false
        historyLoaded = true
        // A selection that's no longer listed would leave its details and diff on screen.
        if let sel = selectedCommit, !isListed(sel) { selectedCommit = nil }
    }

    func loadMoreHistory() async {
        guard !loadingMore, !historyDone else { return }
        loadingMore = true
        let gen = historyGen
        let page = (try? await reader.history(scope: scope, skip: commits.count)) ?? []
        guard gen == historyGen else { return }   // a reset started its own load meanwhile
        loadingMore = false
        commits += page
        graph += layout.append(page)
        if page.count < 500 { historyDone = true }
    }

    /// Rows to show (commit + its graph row), after the filter.
    var historyRows: [HistoryRow] {
        let q = historyFilter.trimmingCharacters(in: .whitespaces)
        let top = worktreeRow.flatMap { q.isEmpty ? [HistoryRow(commit: .worktree(parent: nil), graph: $0)] : nil } ?? []
        return top + zip(commits, graph).compactMap { c, g in
            guard q.isEmpty || c.subject.localizedCaseInsensitiveContains(q) || c.authorName.localizedCaseInsensitiveContains(q)
                || c.authorEmail.localizedCaseInsensitiveContains(q) || c.id.hasPrefix(q.lowercased()) else { return nil }
            return HistoryRow(commit: c, graph: g)
        }
    }

    var selectedCommitObject: Commit? { commits.first { $0.id == selectedCommit } }

    func loadSelectedCommit() async {
        guard let c = selectedCommitObject else {
            commitMessage = ""
            commitFiles = []
            selectedCommitFile = nil
            await showDiff(nil, in: .history)
            return
        }
        async let message = reader.message(c.id)
        async let files = reader.files(sha: c.id, parent: c.parents.first)   // merges: against first parent
        let m = (try? await message) ?? c.subject
        let f = (try? await files) ?? []
        guard selectedCommit == c.id else { return }
        commitMessage = m
        commitFiles = f
        selectedCommitFile = f.first?.id
        await loadSelectedCommitFile()
    }

    func loadSelectedCommitFile() async {
        guard let c = selectedCommitObject, let f = commitFiles.first(where: { $0.id == selectedCommitFile }) else {
            await showDiff(nil, in: .history)
            return
        }
        await showDiff(.commit(sha: c.id, parent: c.parents.first, path: f.path, orig: f.origPath), in: .history)
    }

    /// Jump from Branches: show that ref's history, so its commit is the first row. (SwiftUI's Table can't be
    /// scrolled to a row programmatically, so selecting it deep in the all-branches list would leave it off screen.)
    func show(ref: RefInfo) async {
        historyFilter = ""
        refScope = ref.target
        jumpedRef = ref.name
        await resetHistory()
        selectedCommit = ref.target
        await loadSelectedCommit()
    }

    // MARK: Branches & stashes

    func loadRefs() async {
        refs = (try? await reader.refs()) ?? []
        refsLoaded = true
    }

    func loadStashes() async {
        stashes = (try? await reader.stashes()) ?? []
        stashesLoaded = true
        if let sel = selectedStash, !stashes.contains(where: { $0.id == sel }) { selectedStash = nil }
    }

    func loadSelectedStash() async {
        guard let s = stashes.first(where: { $0.id == selectedStash }) else {
            stashFiles = []
            selectedStashFile = nil
            await showDiff(nil, in: .stashes)
            return
        }
        var files: [StashFile] = []
        if let base = s.parents.first {
            for c in (try? await reader.files(sha: s.sha, parent: base)) ?? [] {
                files.append(StashFile(group: "Changes", change: c,
                                       target: .commit(sha: s.sha, parent: base, path: c.path, orig: c.origPath)))
            }
        }
        if s.parents.count == 3 {   // stash -u keeps untracked files in a third parent
            let u = s.parents[2]
            for c in (try? await reader.files(sha: u, parent: nil)) ?? [] {
                files.append(StashFile(group: "Untracked", change: c, target: .commit(sha: u, parent: nil, path: c.path, orig: nil)))
            }
        }
        guard selectedStash == s.id else { return }
        stashFiles = files
        selectedStashFile = files.first?.id
        await loadSelectedStashFile()
    }

    func loadSelectedStashFile() async {
        await showDiff(stashFiles.first { $0.id == selectedStashFile }?.target, in: .stashes)
    }
}

struct StashFile: Identifiable {
    let group: String          // "Changes" or "Untracked"
    let change: FileChange
    let target: DiffTarget
    var id: String { "\(group):\(change.path)" }
}

struct HistoryRow: Identifiable {
    let commit: Commit
    let graph: GraphRow
    var id: String { commit.id }
    var isWorktree: Bool { commit.id == Commit.worktreeID }
}
