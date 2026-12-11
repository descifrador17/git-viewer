import GitViewerCore
import SwiftUI

struct StashesView: View {
    @Environment(AppModel.self) private var app
    @Bindable var model: RepoModel

    var body: some View {
        Group {
            if model.stashesLoaded && model.stashes.isEmpty {
                ContentUnavailableView("No Stashes", systemImage: "tray")
            } else {
                HSplitView {
                    VSplitView {
                        List(model.stashes, selection: $model.selectedStash) { s in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(s.name).font(.system(.callout, design: .monospaced)).fontWeight(.medium)
                                    Spacer()
                                    Text(app.ago(s.date)).font(.caption).foregroundStyle(.secondary)
                                }
                                Text(s.message).foregroundStyle(.secondary).lineLimit(2)
                            }
                            .padding(.vertical, 2)
                            .tag(s.id)
                        }
                        .frame(minHeight: 120, idealHeight: 220)
                        List(selection: $model.selectedStashFile) {
                            ForEach(["Changes", "Untracked"], id: \.self) { group in
                                let files = model.stashFiles.filter { $0.group == group }
                                if !files.isEmpty {
                                    Section(group) { ForEach(files) { FileRow(change: $0.change).tag($0.id) } }
                                }
                            }
                        }
                        .frame(minHeight: 120)
                    }
                    .frame(minWidth: 280, idealWidth: 360, maxWidth: 520)
                    VStack(spacing: 0) {
                        if let f = model.stashFiles.first(where: { $0.id == model.selectedStashFile }) {
                            DiffHeader(title: f.change.path, detail: [f.group, model.diffs[.stashes]?.lineCounts].compactMap { $0 }.joined(separator: " · "))
                            Divider()
                        }
                        DiffView(diff: model.diffs[.stashes]) { Task { await model.showDiffAnyway(in: .stashes) } }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .frame(minWidth: 320)
                }
            }
        }
        .task { if !model.stashesLoaded { await model.loadStashes() } }
        .onChange(of: model.selectedStash) { Task { await model.loadSelectedStash() } }
        .onChange(of: model.selectedStashFile) { Task { await model.loadSelectedStashFile() } }
    }
}
