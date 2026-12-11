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
}
