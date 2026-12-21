import Core
import PortainerCore
import SharedUI
import SwiftUI

/// One environment's stacks, with search and Create Stack.
struct StacksScreen: View {
    let title: String
    let env: Int
    let host: String?
    let client: any PortainerServicing
    let webBase: URL?
    let server: UUID?

    @State private var model: StacksModel
    @State private var creating: StackEditorModel?
    @State private var opened: String?

    init(title: String, env: Int, host: String?, client: any PortainerServicing, webBase: URL?, server: UUID? = nil) {
        self.title = title
        self.env = env
        self.host = host
        self.client = client
        self.webBase = webBase
        self.server = server
        _model = State(initialValue: StacksModel(env: env, client: client))
    }

    var body: some View {
        LoadableView(model.state, isEmpty: { $0.isEmpty }, emptyTitle: "No Stacks", emptySystemImage: "square.stack.3d.up") {
            await model.load()
        } content: { _ in
            List {
                if model.visibleRows.isEmpty {
                    ContentUnavailableView.search(text: model.search)
                }
                ForEach(model.visibleRows) { row in
                    // A view link: value links registered inside Home's path pushed twice.
                    NavigationLink {
                        stackScreen(row.name)
                    } label: {
                        StackRowView(row: row)
                    }
                }
            }
        }
        .navigationTitle("Stacks")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $model.search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Stack name")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Create Stack", systemImage: "plus") {
                    creating = StackEditorModel(env: env, client: client, stack: nil, file: "services:\n  \n")
                }
            }
        }
        .fullScreenCover(item: Binding(get: { creating.map(EditorItem.init) }, set: { if $0 == nil { creating = nil } })) { item in
            StackEditorScreen(model: item.model) { created in
                await model.load()
                if let created { opened = created.name }
            }
        }
        .navigationDestination(item: $opened) { name in
            stackScreen(name)
        }
        .task { await model.load() }
        .refreshable { await model.load() }
    }

    private func stackScreen(_ name: String) -> some View {
        StackScreen(env: env, name: name, host: host, client: client, webBase: webBase, server: server) {
            await model.load()
        }
    }
}

/// Wraps an editor model for `fullScreenCover(item:)`.
struct EditorItem: Identifiable {
    let model: StackEditorModel
    var id: ObjectIdentifier { ObjectIdentifier(model) }
}

/// Name, status, where it comes from and how many containers run.
struct StackRowView: View {
    let row: StackRow

    var body: some View {
        HStack(spacing: 10) {
            StatusDot(row.stack?.status == .active || (row.isLimited && row.running > 0) ? Color.green : .gray)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.name)
                Text(details)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var details: String {
        let source = row.isLimited ? "Limited" : (row.stack?.isGit == true ? "Git" : "Compose")
        let status = row.stack.map { $0.status == .active ? "Active" : $0.status == .inactive ? "Inactive" : "Unknown" }
        let running = row.containers.isEmpty ? nil : "\(row.running) of \(row.containers.count) running"
        return [status, source, running].compactMap(\.self).joined(separator: " · ")
    }
}
