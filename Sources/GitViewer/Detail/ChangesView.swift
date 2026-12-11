import GitViewerCore
import SwiftUI

struct ChangesView: View {
    @Bindable var model: RepoModel

    var body: some View {
        if let status = model.status, status.changes.isEmpty {
            ContentUnavailableView("No Local Changes", systemImage: "checkmark.circle",
                                   description: Text("The working tree matches the last commit."))
        } else {
            HSplitView {
                WorkingChangesList(model: model).frame(minWidth: 240, idealWidth: 340, maxWidth: 520)
                WorkingChangeDetail(model: model).frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

/// The working copy's files by area. Shared by Changes and History's "Uncommitted changes" row.
struct WorkingChangesList: View {
    @Bindable var model: RepoModel

    private static let sections: [(ChangeArea, String)] = [
        (.conflicted, "Conflicted"), (.staged, "Staged"), (.unstaged, "Unstaged"), (.untracked, "Untracked"),
    ]

    var body: some View {
        List(selection: $model.selectedChange) {
            ForEach(Self.sections, id: \.0) { area, title in
                let items = model.status?.changes(in: area) ?? []
                if !items.isEmpty {
                    Section {
                        ForEach(items) { FileRow(change: $0).tag($0.id) }
                    } header: {
                        HStack {
                            Text(title)
                            Spacer()
                            Text("\(items.count)").monospacedDigit()
                        }
                    }
                }
            }
        }
        .onChange(of: model.selectedChange) { Task { await model.loadSelectedChange() } }
    }
}

/// The selected working-copy file's diff (or an untracked folder's listing).
struct WorkingChangeDetail: View {
    @Bindable var model: RepoModel

    var body: some View {
        VStack(spacing: 0) {
            if let c = model.selectedFileChange {
                DiffHeader(title: c.origPath.map { "\($0) → \(c.path)" } ?? c.path,
                           detail: [areaName(c.area), model.diffs[.changes]?.lineCounts].compactMap { $0 }.joined(separator: " · "))
                Divider()
            }
            if let files = model.untrackedListing {
                List(files, id: \.self) { f in
                    HStack(spacing: 6) { StatusChip(kind: "?"); Text(f).lineLimit(1).truncationMode(.middle) }
                }
            } else {
                DiffView(diff: model.diffs[.changes]) { Task { await model.showDiffAnyway(in: .changes) } }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func areaName(_ a: ChangeArea) -> String {
        switch a {
        case .conflicted: "Conflicted"
        case .staged: "Staged"
        case .unstaged: "Unstaged"
        case .untracked: "Untracked"
        case .committed: "Committed"
        }
    }
}

struct DiffHeader: View {
    let title: String
    let detail: String

    var body: some View {
        HStack {
            Image(systemName: "doc.text").foregroundStyle(.secondary)
            Text(title).fontWeight(.semibold).lineLimit(1).truncationMode(.head)
            Spacer()
            Text(detail).foregroundStyle(.secondary).monospacedDigit()
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .frame(height: 32)
    }
}
