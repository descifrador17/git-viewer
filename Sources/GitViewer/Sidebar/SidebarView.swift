import GitViewerCore
import SwiftUI

struct SidebarView: View {
    @Environment(AppModel.self) private var model
    @FocusState private var filterFocused: Bool

    var body: some View {
        @Bindable var model = model
        List(selection: $model.selection) {
            Section("Repositories") {
                ForEach(model.visibleRoots) { root in
                    // A root is a plain row until its scan lands, then becomes a folder. Rendering it as an empty
                    // folder first made the outline view draw a restored selection twice (rows shifted by one).
                    if let tree = root.tree {
                        NodeView(node: tree, isRoot: true)
                    } else {
                        SidebarRow(path: root.path, isRepo: false, isRoot: true).tag(root.path)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .searchable(text: $model.filter, placement: .sidebar, prompt: "Filter by name or alias")
        .searchFocused($filterFocused)
        .background {
            Button("Filter") { filterFocused = true }.keyboardShortcut("f").opacity(0)
        }
        .onChange(of: model.selection) { model.endRename() }
        .onKeyPress(.return) {
            guard model.renaming == nil, let s = model.selection else { return .ignored }
            model.beginRename(s)
            return .handled
        }
        .alert("Rename “\(model.renaming.map(model.realName) ?? "")”", isPresented: renamingShown, presenting: model.renaming) { path in
            TextField("Name", text: $model.renameDraft)
            Button("Rename") { model.rename(path, to: model.renameDraft) }
            Button("Cancel", role: .cancel) { model.endRename() }
        } message: { _ in
            Text("The new name is shown only in GitViewer. The folder on disk keeps its name. Leave it empty to show the real name again.")
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack {
                Button { model.presentAddFolder() } label: { Label("Add Folder…", systemImage: "plus") }
                    .buttonStyle(.borderless)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.bar)
        }
    }
}

extension SidebarView {
    private var renamingShown: Binding<Bool> {
        Binding(get: { model.renaming != nil }, set: { if !$0 { model.endRename() } })
    }
}

private struct NodeView: View {
    @Environment(AppModel.self) private var model
    let node: TreeNode
    let isRoot: Bool

    var body: some View {
        if node.children.isEmpty {
            SidebarRow(path: node.path, isRepo: node.isRepo, isRoot: isRoot).tag(node.path)
        } else {
            // Folders, and repos with submodules: the row stays selectable, its children fold under it.
            DisclosureGroup(isExpanded: expanded) {
                ForEach(node.children) { NodeView(node: $0, isRoot: false) }
            } label: {
                SidebarRow(path: node.path, isRepo: node.isRepo, isRoot: isRoot)
            }
            .tag(node.path)
        }
    }

    private var expanded: Binding<Bool> {
        Binding(
            get: { !model.filter.isEmpty || !model.collapsed.contains(node.path) },
            set: { open in
                // Write only on a real change: the outline view calls this while laying out, and a
                // no-op write still notifies observers (NSTableView "reentrant operation").
                guard open == model.collapsed.contains(node.path) else { return }
                if open { model.collapsed.remove(node.path) } else { model.collapsed.insert(node.path) }
            })
    }
}
