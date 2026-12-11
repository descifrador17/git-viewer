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
                ToolbarItem(placement: .principal) { tabSwitcher }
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

    /// A segmented control drawn by hand: AppKit's can only show text, and the counts are round badges.
    private var tabSwitcher: some View {
        HStack(spacing: 2) {
            ForEach(RepoTab.allCases) { tab in
                Button { model.tab = tab } label: {
                    HStack(spacing: 5) {
                        Text(tab.rawValue)
                        CountBadge(count: count(tab))
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 24)
                    .background(Capsule().fill(model.tab == tab ? Color.primary.opacity(0.14) : .clear))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                // Without an explicit label the toolbar names every segment after the first ("History").
                .accessibilityLabel(count(tab) > 0 ? "\(tab.rawValue), \(count(tab))" : tab.rawValue)
                .accessibilityAddTraits(model.tab == tab ? .isSelected : [])
            }
        }
        .padding(.horizontal, 2)   // the toolbar draws the capsule around it; a second background clashed
        .fixedSize()   // the toolbar would otherwise squeeze labels to "Chan…"
    }

    private func count(_ tab: RepoTab) -> Int {
        switch tab {
        case .changes: summary?.status.changedPathCount ?? 0
        case .stashes: summary?.status.stashCount ?? 0
        default: 0
        }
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
