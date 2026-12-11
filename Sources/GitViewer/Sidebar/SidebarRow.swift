import AppKit
import GitViewerCore
import SwiftUI

struct SidebarRow: View {
    @Environment(AppModel.self) private var model
    let path: String
    let isRepo: Bool
    let isRoot: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: isRepo ? "arrow.triangle.branch" : "folder")
                .foregroundStyle(isRepo ? Color.secondary : Color.accentColor)
                .frame(width: 16)
            Text(model.displayName(path)).lineLimit(1).layoutPriority(1)
            if model.isPinned(path) {
                Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.secondary).accessibilityLabel("Pinned")
            }
            if let secondary {
                Text(secondary)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 4)
            trailing
        }
        .contextMenu { menu }
    }

    /// The real name next to an alias; roots always show where they live.
    private var secondary: String? {
        if isRoot { return (path as NSString).abbreviatingWithTildeInPath }
        return model.hasAlias(path) ? model.realName(path) : nil
    }

    @ViewBuilder private var trailing: some View {
        if isRoot, let root = model.roots.first(where: { $0.path == path }) {
            if root.isScanning && root.tree == nil {
                ProgressView().controlSize(.small)
            } else if root.isMissing {
                Text("Not found").font(.caption).foregroundStyle(.tertiary)
            }
        }
        if isRepo {
            if model.errors[path] != nil {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    .help(model.errors[path] ?? "")
            } else if let s = model.summaries[path] {
                RepoBadges(summary: s)
            }
        }
    }

    @ViewBuilder private var menu: some View {
        Button(model.isPinned(path) ? "Unpin" : "Pin") { model.togglePin(path) }
        Divider()
        Button("Rename…") { model.beginRename(path) }
        Button("Reset to “\(model.realName(path))”") { model.rename(path, to: nil) }
            .disabled(!model.hasAlias(path))
        Divider()
        Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: path)]) }
        Button("Copy Path") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(path, forType: .string)
        }
        if isRoot {
            Divider()
            Button("Remove from App") { model.removeRoot(path) }
        }
    }
}

struct RepoBadges: View {
    let summary: RepoSummary

    var body: some View {
        let st = summary.status
        HStack(spacing: 4) {
            if let ip = summary.inProgress {
                Text(ip.rawValue)
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5).frame(minHeight: 15)
                    .background(Capsule().fill(.red))
                    .fixedSize()
            }
            if st.changedPathCount > 0 {
                Text("\(st.changedPathCount)")
                    .font(.system(size: 10, weight: .bold)).monospacedDigit()
                    .foregroundStyle(.black.opacity(0.85))
                    .padding(.horizontal, 5).frame(minWidth: 18, minHeight: 15)
                    .background(Capsule().fill(.orange))
                    .fixedSize()
            }
            if st.branch.ahead > 0 { Text("↑\(st.branch.ahead)").font(.caption).monospacedDigit().foregroundStyle(.secondary) }
            if st.branch.behind > 0 { Text("↓\(st.branch.behind)").font(.caption).monospacedDigit().foregroundStyle(.secondary) }
            Text(branchLabel(st.branch))
                .font(.system(size: 10, weight: .medium))
                .lineLimit(1).truncationMode(.middle)
                .padding(.horizontal, 6).frame(minHeight: 15)
                .background(Capsule().fill(.quaternary))
                .frame(maxWidth: 110, alignment: .trailing)
        }
    }
}

/// Branch name, or the short SHA when HEAD is detached.
func branchLabel(_ b: BranchState) -> String {
    b.head ?? b.oid.map { String($0.prefix(7)) } ?? "—"
}
