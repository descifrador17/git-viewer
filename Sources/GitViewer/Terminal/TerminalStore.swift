import AppKit
import GitViewerCore
import Observation
import SwiftTerm

/// One terminal tab: the user's login shell in a pseudo-terminal. The session owns its view, so switching
/// tabs, hiding the panel or SwiftUI rebuilding the hierarchy never ends the shell.
@MainActor @Observable
final class TerminalSession: Identifiable {
    let id: UUID
    /// Where the terminal started (alias path). Fixed: it doesn't follow `cd`.
    let label: String
    @ObservationIgnored let view: LocalProcessTerminalView
    /// A command is running (the shell isn't idle at its prompt).
    private(set) var isBusy = false
    @ObservationIgnored private let exitWatcher: ExitWatcher

    init(label: String, directory: String, onExit: @escaping @MainActor (UUID) -> Void) {
        let id = UUID()
        self.id = id
        self.label = label
        view = LocalProcessTerminalView(frame: NSRect(x: 0, y: 0, width: 640, height: 260))
        view.font = Self.font
        view.nativeBackgroundColor = .textBackgroundColor
        view.nativeForegroundColor = .textColor
        exitWatcher = ExitWatcher { onExit(id) }
        view.processDelegate = exitWatcher

        // The user's normal environment: nothing from the app's read-only git runner leaks in.
        var env = ProcessInfo.processInfo.environment
        env["TERM"] = "xterm-256color"
        env["COLORTERM"] = "truecolor"
        env["TERM_PROGRAM"] = "GitViewer"
        let shell = LoginShell.resolve()
        view.startProcess(executable: shell.path, args: [], environment: env.map { "\($0.key)=\($0.value)" },
                          execName: shell.argv0, currentDirectory: directory)
    }

    /// A Nerd Font if one is installed (prompt themes like powerlevel10k draw icons with it), else SF Mono.
    private static let font: NSFont = {
        let nerd = NSFontManager.shared.availableFontFamilies.sorted()
            .first { $0.hasSuffix(" NF") || $0.contains("Nerd Font") }
        return nerd.flatMap { NSFontManager.shared.font(withFamily: $0, traits: [], weight: 5, size: 12) }
            ?? .monospacedSystemFont(ofSize: 12, weight: .regular)
    }()

    /// The shell leads its own process group; any other foreground group means a command is running.
    func refreshBusy() {
        guard let p = view.process else { return }
        let busy = p.running && tcgetpgrp(p.childfd) != p.shellPid
        if busy != isBusy { isBusy = busy }
    }

    func terminate() {
        if view.process?.running == true { view.terminate() }
    }
}

/// SwiftTerm's delegate; only "the shell exited" matters here.
@MainActor
private final class ExitWatcher: LocalProcessTerminalViewDelegate {
    private let onExit: @MainActor () -> Void
    init(onExit: @escaping @MainActor () -> Void) { self.onExit = onExit }

    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func processTerminated(source: TerminalView, exitCode: Int32?) { onExit() }
    func processFailedToStart(source: TerminalView, error: LocalProcessError) {}   // SwiftTerm prints the error in the tab
}

/// The shared bottom panel: open/closed, height, and the tabs.
@MainActor @Observable
final class TerminalStore {
    private(set) var sessions: [TerminalSession] = []
    var selected: UUID?
    var isOpen: Bool { didSet { UserDefaults.standard.set(isOpen, forKey: "terminalOpen") } }
    var height: Double { didSet { UserDefaults.standard.set(height, forKey: "terminalHeight") } }

    init() {
        isOpen = UserDefaults.standard.bool(forKey: "terminalOpen")
        let h = UserDefaults.standard.double(forKey: "terminalHeight")
        height = h > 0 ? h : 260
    }

    var selectedSession: TerminalSession? { sessions.first { $0.id == selected } ?? sessions.last }
    var busyCount: Int { sessions.filter(\.isBusy).count }

    func open(at path: String, label: String) {
        let session = TerminalSession(label: label, directory: path) { [weak self] id in self?.close(id) }
        sessions.append(session)
        selected = session.id
        isOpen = true
    }

    /// Show/Hide. Showing with no terminals opens one at `target`.
    func toggle(target: () -> (path: String, label: String)) {
        if isOpen {
            isOpen = false
        } else if sessions.isEmpty {
            let t = target()
            open(at: t.path, label: t.label)
        } else {
            isOpen = true
        }
    }

    /// Ends the shell and drops the tab; selects the right-hand neighbour, else the left. Last tab closes the panel.
    func close(_ id: UUID) {
        guard let i = sessions.firstIndex(where: { $0.id == id }) else { return }
        sessions[i].terminate()
        sessions.remove(at: i)
        if selected == id { selected = sessions.isEmpty ? nil : sessions[min(i, sessions.count - 1)].id }
        if sessions.isEmpty { isOpen = false }
    }

    /// ✕ on a tab: asks first if a command is still running.
    func requestClose(_ id: UUID) {
        guard let s = sessions.first(where: { $0.id == id }) else { return }
        s.refreshBusy()
        if s.isBusy {
            let alert = NSAlert()
            alert.messageText = "A command is still running in “\(s.label)”. Close anyway?"
            alert.addButton(withTitle: "Close")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        close(id)
    }

    func refreshBusy() { sessions.forEach { $0.refreshBusy() } }
}
