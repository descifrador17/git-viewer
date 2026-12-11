import GitViewerCore
import SwiftUI

@main
struct GitViewerApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        Window("GitViewer", id: "main") {
            ContentView().environment(model)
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
            }
        }
    }
}

struct ContentView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationSplitView {
            SidebarView().navigationSplitViewColumnWidth(min: 240, ideal: 300, max: 460)
        } detail: {
            DetailView()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await model.refreshAll() }
        }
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
