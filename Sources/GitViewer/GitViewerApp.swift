import GitViewerCore
import SwiftUI

@main
struct GitViewerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel()
    @State private var terminals = TerminalStore()

    var body: some Scene {
        Window("GitViewer", id: "main") {
            ContentView().environment(model).environment(terminals)
                .onAppear { appDelegate.terminals = terminals }
        }
        .defaultSize(width: 1280, height: 800)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Add Folder…") { model.presentAddFolder() }.keyboardShortcut("o")
            }
            CommandGroup(after: .toolbar) {
                Button("Refresh") { Task { await model.refreshAll() } }.keyboardShortcut("r")
                Divider()
                TabCommands()
                Divider()
                Button(terminals.isOpen ? "Hide Terminal" : "Show Terminal") {
                    terminals.toggle(target: model.terminalTarget)
                }
                .keyboardShortcut("`", modifiers: .control)
                Button("New Terminal") {
                    let t = model.terminalTarget()
                    terminals.open(at: t.path, label: t.label)
                }
                .keyboardShortcut("`", modifiers: [.control, .shift])
            }
        }
    }
}

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(TerminalStore.self) private var terminals

    var body: some View {
        NavigationSplitView {
            SidebarView().navigationSplitViewColumnWidth(min: 240, ideal: 300, max: 460)
        } detail: {
            // Main content, then the terminal panel (when open), then the bottom bar — in every detail state.
            GeometryReader { geo in
                VStack(spacing: 0) {
                    DetailView().frame(maxHeight: .infinity)
                    if terminals.isOpen { TerminalPanel(maxHeight: geo.size.height * 0.7) }
                    BottomBar()
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await model.refreshAll() }
        }
        .task {
            // The panel was open when the app quit: reopen it with one terminal in the selected location.
            if terminals.isOpen && terminals.sessions.isEmpty {
                let t = model.terminalTarget()
                terminals.open(at: t.path, label: t.label)
            }
        }
    }
}

/// Asks before quitting while a terminal is still running a command (an editor, a rebase, a long build…).
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var terminals: TerminalStore?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let terminals else { return .terminateNow }
        terminals.refreshBusy()
        let n = terminals.busyCount
        guard n > 0 else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = n == 1
            ? "1 terminal is still running a command. Quit anyway?"
            : "\(n) terminals are still running commands. Quit anyway?"
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn ? .terminateNow : .terminateCancel
    }
}

struct DetailView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.roots.isEmpty {
            ContentUnavailableView {
                Label("No Folders Yet", systemImage: "folder.badge.plus")
            } description: {
                Text("Add a folder and GitViewer lists every git repository inside it.")
            } actions: {
                Button("Add Folder…") { model.presentAddFolder() }
            }
        } else if let sel = model.selection, let error = model.errors[sel] {
            ContentUnavailableView("Can’t Read This Repository", systemImage: "exclamationmark.triangle",
                                   description: Text(error))
        } else if let sel = model.selection, model.isRepo(sel) {
            RepoDetailView(path: sel, runner: model.runner).id(sel)
        } else if let sel = model.selection, model.node(at: sel) != nil {
            FolderOverview(folder: sel)
        } else {
            ContentUnavailableView("Select a Repository", systemImage: "sidebar.left",
                                   description: Text("Pick a repository or folder in the sidebar."))
        }
    }
}

/// View → Changes / History / Branches / Stashes (⌘1–⌘4) for the open repo.
struct TabCommands: View {
    @FocusedBinding(\.repoTab) private var tab

    var body: some View {
        ForEach(Array(RepoTab.allCases.enumerated()), id: \.element) { i, t in
            Button(t.rawValue) { tab = t }
                .keyboardShortcut(KeyEquivalent(Character(String(i + 1))))
                .disabled(tab == nil)
        }
    }
}
