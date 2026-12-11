import AppKit
import GitViewerCore
import SwiftUI

struct HistoryView: View {
    @Bindable var model: RepoModel

    var body: some View {
        VSplitView {
            VStack(spacing: 0) {
                filterBar
                Divider()
                if model.historyLoaded {
                    CommitTable(model: model)
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)   // table is built with its first page
                }
            }
            .frame(minHeight: 200, idealHeight: 400)
            HSplitView {
                if model.selectedCommit == Commit.worktreeID {   // the uncommitted row: the working copy, as in Changes
                    WorkingChangesList(model: model).frame(minWidth: 340, idealWidth: 420, maxWidth: 640)
                    WorkingChangeDetail(model: model).frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    CommitInfo(model: model).frame(minWidth: 340, idealWidth: 420, maxWidth: 640)
                    VStack(spacing: 0) {
                        if let f = model.commitFiles.first(where: { $0.id == model.selectedCommitFile }) {
                            DiffHeader(title: f.origPath.map { "\($0) → \(f.path)" } ?? f.path,
                                       detail: model.diffs[.history]?.lineCounts ?? "")
                            Divider()
                        }
                        DiffView(diff: model.diffs[.history]) { Task { await model.showDiffAnyway(in: .history) } }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .frame(minWidth: 320)
                }
            }
            // A split view nested in another asks for ~1280 pt unless given an ideal width, which pushed
            // History (filter field, Date column, diff) past the window's right edge.
            .frame(minWidth: 660, idealWidth: 700, maxWidth: .infinity, minHeight: 280, idealHeight: 320)
        }
        .task { if !model.historyLoaded { await model.resetHistory() } }
        .onChange(of: model.selectedCommit) {
            // Like a commit, the uncommitted row opens on its first file (in list order).
            if model.selectedCommit == Commit.worktreeID, model.selectedFileChange == nil {
                let areas: [ChangeArea] = [.conflicted, .staged, .unstaged, .untracked]
                model.selectedChange = areas.lazy.compactMap { model.status?.changes(in: $0).first?.id }.first
                // The list appears in this same update, so its onChange won't see this as a change.
                Task { await model.loadSelectedChange() }
            }
            Task { await model.loadSelectedCommit() }
        }
        .onChange(of: model.selectedCommitFile) { Task { await model.loadSelectedCommitFile() } }
        .onChange(of: model.currentBranchOnly) { Task { await model.scopeChanged() } }
        .onChange(of: model.showRemoteBranches) { Task { await model.scopeChanged() } }
    }

    private var filterBar: some View {
        HStack(spacing: 14) {
            if let ref = model.jumpedRef {
                Label("Showing history of \(ref)", systemImage: "arrow.triangle.branch").foregroundStyle(.secondary)
                Button("Show All Branches") { Task { await model.scopeChanged() } }
            } else {
                Toggle("Current branch only", isOn: $model.currentBranchOnly)
                Toggle("Show remote branches", isOn: $model.showRemoteBranches).disabled(model.currentBranchOnly)
            }
            Spacer()
            TextField("Filter by message, author or commit", text: $model.historyFilter)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 280)
        }
        .toggleStyle(.checkbox)
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }
}

private struct CommitTable: View {
    @Bindable var model: RepoModel

    var body: some View {
        let rows = model.historyRows
        let lanes = rows.map(\.graph.width).max() ?? 1
        let graphWidth = min(max(CGFloat(lanes) * GraphCell.laneWidth + 24, 44), 220)   // + cell padding
        let lastIDs = Set(rows.suffix(50).map(\.id))

        Table(rows, selection: $model.selectedCommit) {
            TableColumn("Graph") { r in
                GraphCell(row: r.graph, hollow: r.isWorktree || r.commit.parents.count > 1)
                    .padding(.vertical, -6)   // reach the row edges so lines join between rows
                    .onAppear { if lastIDs.contains(r.id) { Task { await model.loadMoreHistory() } } }
            }
            .width(graphWidth)
            TableColumn("Description") { r in
                HStack(spacing: 4) {
                    ForEach(r.commit.refs, id: \.self) { RefChip(ref: $0) }
                    Text(r.commit.subject).lineLimit(1).fontWeight(r.isWorktree ? .semibold : nil)
                    if r.isWorktree { CountBadge(count: model.status?.changedPathCount ?? 0) }
                }
            }
            .width(min: 200, ideal: 520)
            TableColumn("Commit") { r in
                Text(r.isWorktree ? "" : r.commit.id.prefix(7)).font(.system(.body, design: .monospaced)).foregroundStyle(.secondary)
            }
            .width(min: 60, ideal: 72, max: 90)
            TableColumn("Author") { r in
                if !r.isWorktree { HStack(spacing: 6) {
                    Avatar(name: r.commit.authorName, email: r.commit.authorEmail)
                    Text(r.commit.authorName).lineLimit(1)
                } }
            }
            .width(min: 90, ideal: 170)
            TableColumn("Date") { r in
                Text(r.isWorktree ? "" : historyDate(r.commit.date)).foregroundStyle(.secondary).lineLimit(1)
            }
            .width(min: 110, ideal: 160)
        }
        .contextMenu(forSelectionType: String.self) { ids in
            if let id = ids.first, id != Commit.worktreeID {
                Button("Copy Commit ID") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(id, forType: .string)
                }
            }
        }
        .overlay {
            if model.historyLoaded && model.commits.isEmpty && model.worktreeRow == nil {
                ContentUnavailableView("No Commits Yet", systemImage: "clock")
            }
        }
    }
}

private struct CommitInfo: View {
    @Bindable var model: RepoModel

    var body: some View {
        if let c = model.selectedCommitObject {
            VStack(alignment: .leading, spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(model.commitMessage).font(.body.weight(.medium)).textSelection(.enabled)
                        HStack(spacing: 6) {
                            Avatar(name: c.authorName, email: c.authorEmail)
                            Text("\(c.authorName) <\(c.authorEmail)>").textSelection(.enabled)
                        }
                        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 3) {
                            GridRow { label("Date"); Text(c.date.formatted(date: .abbreviated, time: .standard)) }
                            GridRow { label("Commit"); Text(c.id).font(.system(.callout, design: .monospaced)).textSelection(.enabled) }
                            if !c.parents.isEmpty {
                                GridRow {
                                    label(c.parents.count > 1 ? "Parents" : "Parent")
                                    Text(c.parents.map { String($0.prefix(7)) }.joined(separator: "  "))
                                        .font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                                }
                            }
                        }
                        .font(.callout)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                }
                .frame(maxHeight: 190)
                Divider()
                List(model.commitFiles, selection: $model.selectedCommitFile) { FileRow(change: $0).tag($0.id) }
            }
        } else {
            ContentUnavailableView("No Commit Selected", systemImage: "point.3.connected.trianglepath.dotted")
        }
    }

    private func label(_ s: String) -> some View {
        Text(s).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
    }
}

struct RefChip: View {
    let ref: RefLabel

    var body: some View {
        let (bg, fg): (Color, Color) = switch ref.kind {
        case .local: (.blue, .white)
        case .remote: (.green, .black)
        case .tag: (.yellow, .black)
        case .head: (.clear, .primary)
        }
        HStack(spacing: 2) {
            if ref.kind == .tag { Image(systemName: "tag.fill").imageScale(.small) }
            if ref.kind == .local || ref.kind == .remote { Image(systemName: "arrow.triangle.branch").imageScale(.small) }
            Text(ref.name)
        }
        .font(.system(size: 10, weight: ref.isCurrent ? .bold : .medium))
        .foregroundStyle(fg.opacity(0.9))
        .padding(.horizontal, 5).padding(.vertical, 1)
        .background(RoundedRectangle(cornerRadius: 4).fill(bg.opacity(ref.kind == .head ? 0 : 0.85)))
        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(ref.isCurrent ? Color.primary.opacity(0.7) : .clear, lineWidth: 1))
        .fixedSize()
    }
}

/// A count in a round badge (a capsule once it has two digits). Hidden at 0.
struct CountBadge: View {
    let count: Int

    var body: some View {
        if count > 0 {
            Text("\(count)")
                .font(.caption2.weight(.bold)).monospacedDigit()
                .padding(.horizontal, 4)
                .frame(minWidth: 16, minHeight: 16)
                .background(Capsule().fill(.secondary.opacity(0.3)))
                .fixedSize()
        }
    }
}

/// Coloured initials; colour is a stable hash of the email (no network, no Gravatar).
struct Avatar: View {
    let name: String
    let email: String

    var body: some View {
        let initials = name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
        let hash = email.lowercased().utf8.reduce(UInt32(5381)) { ($0 &<< 5) &+ $0 &+ UInt32($1) }
        Circle()
            .fill(GraphCell.palette[Int(hash % UInt32(GraphCell.palette.count))].gradient)
            .overlay(Text(initials.isEmpty ? "?" : initials).font(.system(size: 8, weight: .bold)).foregroundStyle(.white))
            .frame(width: 16, height: 16)
    }
}

/// "Today 8:26 PM", "Yesterday 3:04 AM", or "8 Dec 2026 12:34 PM".
func historyDate(_ d: Date) -> String {
    let cal = Calendar.current
    let time = d.formatted(date: .omitted, time: .shortened)
    if cal.isDateInToday(d) { return "Today \(time)" }
    if cal.isDateInYesterday(d) { return "Yesterday \(time)" }
    return "\(d.formatted(.dateTime.day().month(.abbreviated).year())) \(time)"
}
