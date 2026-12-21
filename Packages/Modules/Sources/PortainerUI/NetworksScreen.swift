import Core
import PortainerCore
import SharedUI
import SwiftUI

/// One environment's networks with their containers. Docker's own networks can't be removed.
struct NetworksScreen: View {
    let env: Int
    let webBase: URL?

    @Environment(FeedbackCenter.self) private var feedback
    @Environment(\.openURL) private var openURL
    @State private var model: NetworksModel
    @State private var removing: NetworkRow?

    init(env: Int, client: any PortainerServicing, webBase: URL?) {
        self.env = env
        self.webBase = webBase
        _model = State(initialValue: NetworksModel(env: env, client: client))
    }

    var body: some View {
        LoadableView(model.state, isEmpty: { $0.isEmpty }, emptyTitle: "No Networks", emptySystemImage: "network") {
            await model.load()
        } content: { rows in
            List {
                ForEach(rows) { row in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.network.name)
                        Text([row.network.driver.isEmpty ? nil : row.network.driver, row.network.subnets.isEmpty ? nil : row.network.subnets.joined(separator: ", ")]
                            .compactMap(\.self).joined(separator: " · "))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                        Text(row.containers.isEmpty ? "No containers" : row.containers.formatted())
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .lineLimit(3)
                    }
                    .contextMenu {
                        if row.canRemove {
                            Button("Remove", systemImage: "trash", role: .destructive) { removing = row }
                        }
                    }
                .confirmationDialog(
                    "Remove \(removing?.network.name ?? "network")?", isPresented: Binding(get: { removing?.id == row.id }, set: { if !$0, removing?.id == row.id { removing = nil } }),
                    titleVisibility: .visible, presenting: removing
                ) { row in
                    Button("Remove", role: .destructive) {
                        Task {
                            await feedback.run("Removing \(row.network.name)", success: "Removed \(row.network.name)") { () async throws(APIError) in
                                try await model.remove(row)
                            }
                        }
                    }
                } message: { row in
                    Text(row.containers.isEmpty
                        ? "The network is deleted."
                        : "Used by \(row.containers.formatted()). Docker refuses to remove a network with containers on it.")
                }
                }
            }
        }
        .navigationTitle("Networks")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let page = PortainerPages.url(webBase, env: env, page: "networks") {
                ToolbarItem(placement: .primaryAction) {
                    Button("Open in Portainer", systemImage: "safari") { openURL(page) }
                }
            }
        }
        .task { await model.load() }
        .refreshable { await model.load() }
    }
}
