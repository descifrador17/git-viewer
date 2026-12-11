import AppKit
import GitViewerCore
import SwiftUI

/// Unified diff with old/new line-number gutters. Read-only; lines are selectable for copying.
struct DiffView: View {
    let diff: FileDiff?
    let onShowAnyway: () -> Void

    var body: some View {
        switch diff {
        case nil:
            ContentUnavailableView("No File Selected", systemImage: "doc.text.magnifyingglass")
        case .binary:
            notice("Binary file. No preview.", symbol: "doc.zipper")
        case .notice(let text):
            notice(text, symbol: "info.circle")
        case .tooLarge(let lines, let bytes):
            ContentUnavailableView {
                Label("Large Diff", systemImage: "doc.text")
            } description: {
                Text("\(lines.formatted()) lines, \(Int64(bytes).formatted(.byteCount(style: .file))).")
            } actions: {
                Button("Show Anyway", action: onShowAnyway)
            }
        case .hunks(let hunks):
            HunksView(hunks: hunks)
        }
    }

    private func notice(_ text: String, symbol: String) -> some View {
        ContentUnavailableView(text, systemImage: symbol)
    }
}

private struct HunksView: View {
    let hunks: [Hunk]

    static let font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
    static let charWidth = ("M" as NSString).size(withAttributes: [.font: font]).width
    static let rowHeight: CGFloat = 16

    var body: some View {
        let maxNo = hunks.flatMap(\.lines).compactMap { max($0.oldNo ?? 0, $0.newNo ?? 0) }.max() ?? 0
        let gutter = CGFloat(max(String(maxNo).count, 3)) * Self.charWidth + 12
        let longest = hunks.flatMap(\.lines).map { $0.text.count }.max() ?? 0
        let contentWidth = gutter * 2 + CGFloat(longest + 2) * Self.charWidth + 40

        GeometryReader { geo in
            let width = max(contentWidth, geo.size.width)
            ScrollView([.vertical, .horizontal]) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(hunks.enumerated()), id: \.offset) { _, hunk in
                        Text(hunk.header)
                            .font(Font(Self.font))
                            .foregroundStyle(.secondary)
                            .padding(.leading, 8)
                            .frame(width: width, height: 22, alignment: .leading)
                            .background(Color.secondary.opacity(0.12))
                        ForEach(Array(hunk.lines.enumerated()), id: \.offset) { _, line in
                            LineRow(line: line, gutter: gutter, width: width)
                        }
                    }
                }
                .textSelection(.enabled)
            }
            .defaultScrollAnchor(.topLeading)   // short diffs sit at the top, not centred
        }
    }
}

private struct LineRow: View {
    let line: DiffLine
    let gutter: CGFloat
    let width: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            number(line.oldNo)
            number(line.newNo)
            Text(prefix + line.text.replacingOccurrences(of: "\t", with: "    "))
                .foregroundStyle(textColor)
                .padding(.leading, 6)
                .fixedSize()
        }
        .font(Font(HunksView.font))
        .frame(width: width, height: HunksView.rowHeight, alignment: .leading)
        .background(background)
    }

    private func number(_ n: Int?) -> some View {
        Text(n.map(String.init) ?? "")
            .foregroundStyle(.tertiary)
            .frame(width: gutter, alignment: .trailing)
            .padding(.trailing, 4)
    }

    private var prefix: String {
        switch line.kind {
        case .add: "+"
        case .del: "-"
        case .context: " "
        case .meta: ""
        }
    }

    private var textColor: Color {
        switch line.kind {
        case .meta: .secondary
        default: .primary
        }
    }

    private var background: Color {
        switch line.kind {
        case .add: .green.opacity(0.16)
        case .del: .red.opacity(0.16)
        default: .clear
        }
    }
}

/// Coloured status letter used by every file list.
struct StatusChip: View {
    let kind: Character

    var body: some View {
        Text(String(kind))
            .font(.system(size: 9, weight: .heavy, design: .rounded))
            .foregroundStyle(.black.opacity(0.8))
            .frame(width: 15, height: 15)
            .background(RoundedRectangle(cornerRadius: 3.5).fill(color))
    }

    private var color: Color {
        switch kind {
        case "M": .orange
        case "A": .green
        case "D", "U": .red
        case "R", "C": .purple
        default: .gray
        }
    }
}

/// A file row: chip, name, parent folder (renames show old → new).
struct FileRow: View {
    let change: FileChange

    var body: some View {
        HStack(spacing: 6) {
            StatusChip(kind: change.kind)
            if let orig = change.origPath {
                Text("\(name(orig)) → \(name(change.path))").lineLimit(1).truncationMode(.middle)
            } else {
                Text(name(change.path)).lineLimit(1)
            }
            Text(folder(change.path)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
        }
    }

    private func name(_ p: String) -> String {
        p.hasSuffix("/") ? (String(p.dropLast()) as NSString).lastPathComponent + "/" : (p as NSString).lastPathComponent
    }

    private func folder(_ p: String) -> String {
        let trimmed = p.hasSuffix("/") ? String(p.dropLast()) : p
        return (trimmed as NSString).deletingLastPathComponent
    }
}

extension FileDiff {
    /// "+4 −1" for the header, nil when not a text diff.
    var lineCounts: String? {
        guard case .hunks(let h) = self else { return nil }
        let lines = h.flatMap(\.lines)
        return "+\(lines.filter { $0.kind == .add }.count) −\(lines.filter { $0.kind == .del }.count)"
    }
}
