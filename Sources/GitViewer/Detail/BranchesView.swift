import GitViewerCore
import SwiftUI

struct BranchesView: View {
    @Environment(AppModel.self) private var app
    @Bindable var model: RepoModel
    @State private var selection: RefInfo.ID?

    var body: some View {
        Group {
            if model.refsLoaded && model.refs.isEmpty {
                ContentUnavailableView("No Branches Yet", systemImage: "arrow.triangle.branch")
            } else {
                table
            }
        }
        .task { if !model.refsLoaded { await model.loadRefs() } }
    }

    private var table: some View {
        let local = model.refs.filter { $0.kind == .local }
        let remotes = Dictionary(grouping: model.refs.filter { $0.kind == .remote }) { $0.name.split(separator: "/").first.map(String.init) ?? "" }
        let tags = model.refs.filter { $0.kind == .tag }
        let current = model.status?.branch.head

        return Table(of: RefInfo.self, selection: $selection) {
            TableColumn("Name") { r in
                HStack(spacing: 6) {
                    Image(systemName: r.kind == .tag ? "tag" : "arrow.triangle.branch").foregroundStyle(.secondary)
                    Text(r.name).fontWeight(r.kind == .local && r.name == current ? .semibold : .regular).lineLimit(1)
                    if r.kind == .local && r.name == current {
                        Circle().fill(.blue).frame(width: 7, height: 7).help("Checked out")
                    }
                }
            }
            .width(min: 160, ideal: 260)
            TableColumn("Tracks") { r in
                Text(r.upstream ?? "").foregroundStyle(.secondary).lineLimit(1)
            }
            .width(min: 90, ideal: 180)
            TableColumn("±") { r in
                if r.gone {
                    Text("gone").foregroundStyle(.red)
                } else {
                    Text([r.ahead > 0 ? "↑\(r.ahead)" : nil, r.behind > 0 ? "↓\(r.behind)" : nil].compactMap { $0 }.joined(separator: " "))
                        .monospacedDigit()
                }
            }
            .width(min: 50, ideal: 80)
            TableColumn("Last Commit") { r in Text(r.subject).lineLimit(1) }
            TableColumn("When") { r in
                Text(app.ago(r.date)).foregroundStyle(.secondary).lineLimit(1)
            }
            .width(min: 80, ideal: 120)
        } rows: {
            Section("Local") { ForEach(local) { TableRow($0) } }
            ForEach(remotes.keys.sorted(), id: \.self) { remote in
                Section("Remote · \(remote)") { ForEach(remotes[remote] ?? []) { TableRow($0) } }
            }
            if !tags.isEmpty {
                Section("Tags · \(tags.count)") { ForEach(tags) { TableRow($0) } }
            }
        }
        .contextMenu(forSelectionType: RefInfo.ID.self) { ids in
            Button("Show in History") { show(ids.first) }
        } primaryAction: { ids in
            show(ids.first)
        }
    }

    /// Double-click / Return: jump to the ref's commit in History.
    private func show(_ id: RefInfo.ID?) {
        guard let ref = model.refs.first(where: { $0.id == id }) else { return }
        model.tab = .history
        Task { await model.selectCommit(ref.target) }
    }
}
