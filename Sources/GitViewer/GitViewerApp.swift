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
        } else if let sel = model.selection {
            Text(model.displayName(sel)).font(.title2).foregroundStyle(.secondary)
                .navigationTitle(model.displayName(sel))
        } else {
            ContentUnavailableView("Select a Repository", systemImage: "sidebar.left",
                                   description: Text("Pick a repository or folder in the sidebar."))
        }
    }
}
