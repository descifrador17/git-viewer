import GitViewerCore
import SwiftUI

struct RepoDetailView: View {
    @Environment(AppModel.self) private var app
    @State private var model: RepoModel

    init(path: String, runner: GitRunner) {
        _model = State(initialValue: RepoModel(path: path, reader: RepoReader(path: path, runner: runner)))
    }

    var body: some View {
        content
            .task { await model.reload(gitChanged: true) }
            .onChange(of: app.detailPulse) {
                if let p = app.detailPulse, p.repo == model.path { Task { await model.reload(gitChanged: p.gitChanged) } }
            }
            .focusedSceneValue(\.repoTab, $model.tab)
            .navigationTitle(app.displayName(model.path))
            .navigationSubtitle(subtitle)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("Section", selection: $model.tab) {
                        ForEach(RepoTab.allCases) { Text(label($0)).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
            }
    }

    @ViewBuilder private var content: some View {
        switch model.tab {
        case .changes: ChangesView(model: model)
        case .history: HistoryView(model: model)
        case .branches: BranchesView(model: model)
        case .stashes: StashesView(model: model)
        }
    }

    private var summary: RepoSummary? { app.summaries[model.path] }

    private func label(_ tab: RepoTab) -> String {
        let n = switch tab {
        case .changes: summary?.status.changedPathCount ?? 0
        case .stashes: summary?.status.stashCount ?? 0
        default: 0
        }
        return n > 0 ? "\(tab.rawValue) \(n)" : tab.rawValue
    }

    private var subtitle: String {
        var parts = [app.location(of: model.path)]
        if let s = summary {
            var branch = branchLabel(s.status.branch)
            if s.status.branch.ahead > 0 { branch += " ↑\(s.status.branch.ahead)" }
            if s.status.branch.behind > 0 { branch += " ↓\(s.status.branch.behind)" }
            parts.append(branch)
            parts.append(s.lastFetch.map { "fetched \(app.ago($0))" } ?? "never fetched")
        }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
