import AppKit
import SwiftTerm
import SwiftUI

/// Shows a session's own terminal view (never a new one), so the shell survives SwiftUI rebuilding things.
struct TerminalHost: NSViewRepresentable {
    let session: TerminalSession

    func makeNSView(context: Context) -> TerminalContainer { TerminalContainer(session.view) }
    func updateNSView(_ nsView: TerminalContainer, context: Context) {}
}

/// Hosts the session's terminal view and focuses it once it is actually in a window. An async
/// makeFirstResponder could run before SwiftUI attached the view (seen after closing a tab), leaving the
/// next tab unfocused.
final class TerminalContainer: NSView {
    let terminal: LocalProcessTerminalView

    init(_ terminal: LocalProcessTerminalView) {
        self.terminal = terminal
        super.init(frame: .zero)
        terminal.removeFromSuperview()
        terminal.frame = bounds
        terminal.autoresizingMask = [.width, .height]
        addSubview(terminal)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(terminal)   // type straight away
    }
}

/// The bottom terminal panel: resize edge, tab strip, active terminal.
struct TerminalPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(TerminalStore.self) private var store
    let maxHeight: CGFloat
    @State private var dragStart: Double?

    var body: some View {
        VStack(spacing: 0) {
            resizeEdge
            tabStrip
            Divider()
            if let s = store.selectedSession {
                TerminalHost(session: s).id(s.id).padding(.leading, 6)
            } else {
                Color.clear
            }
        }
        .frame(height: min(max(store.height, 120), max(maxHeight, 120)))
        .background(Color(nsColor: .textBackgroundColor))
        // Busy dots: polled only while the panel is on screen.
        .task {
            while !Task.isCancelled {
                store.refreshBusy()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private var resizeEdge: some View {
        Rectangle()
            .fill(Color.clear)
            .frame(height: 6)
            .overlay(alignment: .top) { Divider() }
            .contentShape(Rectangle())
            .onHover { inside in if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() } }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { drag in
                        let start = dragStart ?? store.height
                        dragStart = start
                        store.height = min(max(start - drag.translation.height, 120), maxHeight)
                    }
                    .onEnded { _ in dragStart = nil }
            )
    }

    private var tabStrip: some View {
        HStack(spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(store.sessions) { s in
                        TabChip(session: s, isSelected: s.id == store.selectedSession?.id,
                                select: { store.selected = s.id }, close: { store.requestClose(s.id) })
                    }
                }
            }
            .fixedSize(horizontal: true, vertical: false)
            Button {
                let t = model.terminalTarget()
                store.open(at: t.path, label: t.label)
            } label: {
                Image(systemName: "plus")
            }
            .buttonStyle(.borderless)
            .help("New Terminal (⌃⇧`)")
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.bar)
    }
}

private struct TabChip: View {
    let session: TerminalSession
    let isSelected: Bool
    let select: () -> Void
    let close: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(session.isBusy ? Color.green : Color.clear)
                .frame(width: 6, height: 6)
                .help(session.isBusy ? "A command is running" : "")
            Text(session.label).lineLimit(1)
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
            }
            .buttonStyle(.borderless)
            .opacity(isSelected || hovering ? 1 : 0.35)
            .help("Close Terminal")
        }
        .font(.callout)
        .foregroundStyle(isSelected ? .primary : .secondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 6).fill(isSelected ? Color.primary.opacity(0.12) : .clear))
        .contentShape(Rectangle())
        .onTapGesture(perform: select)
        .onHover { hovering = $0 }
    }
}

/// The slim bar under the main area with the Terminal toggle.
struct BottomBar: View {
    @Environment(AppModel.self) private var model
    @Environment(TerminalStore.self) private var store

    var body: some View {
        HStack(spacing: 10) {
            Button { store.toggle(target: model.terminalTarget) } label: {
                Label("Terminal", systemImage: "terminal")
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 6).fill(store.isOpen ? Color.primary.opacity(0.12) : .clear))
            .help(store.isOpen ? "Hide Terminal (⌃`)" : "Show Terminal (⌃`)")
            Spacer()
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}
