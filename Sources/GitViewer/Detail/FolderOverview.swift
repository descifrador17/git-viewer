import GitViewerCore
import SwiftUI

/// Every repo under a folder in one table: the "glance across all clones" screen.
struct FolderOverview: View {
    @Environment(AppModel.self) private var app
    let folder: String
    @State private var selection: String?

    private struct Row: Identifiable {
        let id: String
        let name: String
        let summary: RepoSummary?
        let error: String?
    }

    var body: some View {
        let rows = app.repos(under: folder).map {
            Row(id: $0, name: app.aliasChain(from: folder, to: $0).joined(separator: " / "),
                summary: app.summaries[$0], error: app.errors[$0])
        }
        let dirty = rows.filter { ($0.summary?.status.changedPathCount ?? 0) > 0 }.count

        Table(rows, selection: $selection) {
                TableColumn("Repository") { r in
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.triangle.branch").foregroundStyle(.secondary)
                        Text(r.name).lineLimit(1)
                        if let ip = r.summary?.inProgress { Chip(text: ip.rawValue, color: .red, strong: true) }
                    }
                }
                .width(min: 160, ideal: 220)
                TableColumn("Branch") { r in
                    if let s = r.summary { Text(branchLabel(s.status.branch)).lineLimit(1).truncationMode(.middle) }
                }
                .width(min: 90, ideal: 150)
                TableColumn("Changes") { r in
                    if let e = r.error {
                        Label(e, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).lineLimit(1)
                    } else if let s = r.summary?.status {
                        ChangeChips(status: s)
                    }
                }
                .width(min: 140, ideal: 220)
                TableColumn("vs Upstream") { r in
                    if let b = r.summary?.status.branch { Text(upstreamText(b)).foregroundStyle(upstreamQuiet(b) ? .secondary : .primary) }
                }
                .width(min: 80, ideal: 110)
                TableColumn("Last Commit") { r in
                    if let s = r.summary, let subject = s.lastSubject {
                        HStack(spacing: 4) {
                            Text(subject).lineLimit(1)
                            if let d = s.lastDate { Text("· \(d.formatted(.relative(presentation: .named)))").foregroundStyle(.secondary).fixedSize() }
                        }
                    }
                }
            }
            .contextMenu(forSelectionType: String.self) { _ in } primaryAction: { ids in
                if let id = ids.first { app.selection = id }
            }
        .navigationTitle(app.displayName(folder))
        .navigationSubtitle("\((folder as NSString).abbreviatingWithTildeInPath) · \(rows.count) repos · \(dirty) with changes")
    }

    private func upstreamText(_ b: BranchState) -> String {
        if b.upstream == nil { return "no upstream" }
        if b.upstreamGone { return "gone" }
        if b.ahead == 0 && b.behind == 0 { return "up to date" }
        return [b.ahead > 0 ? "↑\(b.ahead)" : nil, b.behind > 0 ? "↓\(b.behind)" : nil].compactMap { $0 }.joined(separator: " ")
    }

    private func upstreamQuiet(_ b: BranchState) -> Bool {
        b.upstream == nil || (b.ahead == 0 && b.behind == 0 && !b.upstreamGone)
    }
}

private struct ChangeChips: View {
    let status: RepoStatus

    var body: some View {
        let counts: [(Int, String, Color)] = [
            (status.changes(in: .conflicted).count, "conflict", .red),
            (status.changes(in: .staged).count, "staged", .green),
            (status.changes(in: .unstaged).count, "unstaged", .orange),
            (status.changes(in: .untracked).count, "new", .gray),
        ].filter { $0.0 > 0 }
        if counts.isEmpty {
            Text("clean").foregroundStyle(.secondary)
        } else {
            HStack(spacing: 4) {
                ForEach(counts, id: \.1) { Chip(text: "\($0.0) \($0.1)", color: $0.2) }
            }
        }
    }
}

struct Chip: View {
    let text: String
    let color: Color
    var strong = false

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: strong ? .bold : .medium))
            .foregroundStyle(strong ? Color.white : color)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 4).fill(strong ? color : color.opacity(0.18)))
            .fixedSize()
    }
}
