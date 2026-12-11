import GitViewerCore
import Observation
import SwiftUI

enum RepoTab: String, CaseIterable, Identifiable {
    case changes = "Changes", history = "History", branches = "Branches", stashes = "Stashes"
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
    var tab: RepoTab = .changes

    // Changes
    private(set) var status: RepoStatus?
    var selectedChange: FileChange.ID?
    private(set) var untrackedListing: [String]?

    // History
    var currentBranchOnly = false
    var showRemoteBranches = true
    private var refScope: String?            // set when jumping to a commit beyond the paging cap
    private(set) var commits: [Commit] = []
    private(set) var graph: [GraphRow] = []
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
        if gitChanged && historyLoaded {
            let keep = selectedCommit
            await resetHistory()
            if let keep, commits.contains(where: { $0.id == keep }) { selectedCommit = keep } else { selectedCommit = nil }
        }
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
        await resetHistory()
    }

    /// Loads the first page and swaps it in at once (never empties the table in between).
    func resetHistory() async {
        historyGen += 1
        let gen = historyGen
        loadingMore = true
        let page = (try? await reader.history(scope: scope, skip: 0)) ?? []
        guard gen == historyGen else { return }   // a newer reset owns the state now
        var fresh = GraphLayout()
        let rows = fresh.append(page)
        layout = fresh
        commits = page
        graph = rows
        historyDone = page.count < 500
        loadingMore = false
        historyLoaded = true
        // A selection that's no longer listed would leave its details and diff on screen.
        if let sel = selectedCommit, !commits.contains(where: { $0.id == sel }) { selectedCommit = nil }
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
        return zip(commits, graph).compactMap { c, g in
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

    /// Selects a commit in History, paging up to 5,000 commits to find it, else showing that commit's history alone.
    func selectCommit(_ sha: String) async {
        historyFilter = ""
        if !historyLoaded { await resetHistory() }
        while !commits.contains(where: { $0.id == sha }) && !historyDone && commits.count < 5_000 {
            let before = commits.count
            await loadMoreHistory()
            if commits.count == before { break }
        }
        if !commits.contains(where: { $0.id == sha }) {
            refScope = sha
            await resetHistory()
        }
        selectedCommit = sha
        await loadSelectedCommit()
    }
}

struct HistoryRow: Identifiable {
    let commit: Commit
    let graph: GraphRow
    var id: String { commit.id }
}
