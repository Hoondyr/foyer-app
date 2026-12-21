import Core
import PortainerCore
import SharedUI
import SwiftUI

/// One environment's volumes: which are unused, Remove and Remove Unused.
struct VolumesScreen: View {
    let env: Int
    let webBase: URL?

    @Environment(FeedbackCenter.self) private var feedback
    @Environment(\.openURL) private var openURL
    @State private var model: VolumesModel
    @State private var removing: VolumeRow?
    @State private var confirmPrune = false

    init(env: Int, client: any PortainerServicing, webBase: URL?) {
        self.env = env
        self.webBase = webBase
        _model = State(initialValue: VolumesModel(env: env, client: client))
    }

    var body: some View {
        LoadableView(model.state, isEmpty: { $0.isEmpty }, emptyTitle: "No Volumes", emptySystemImage: "externaldrive") {
            await model.load()
        } content: { rows in
            List {
                ForEach(rows) { row in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.volume.name)
                            .lineLimit(2)
                            .textSelection(.enabled)
                        Text([row.volume.driver.isEmpty ? nil : row.volume.driver, row.volume.created?.formatted(.relative(presentation: .named))]
                            .compactMap(\.self).joined(separator: " · "))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Text(row.isUnused ? "Unused" : "Used by \(row.usedBy.formatted())")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .lineLimit(2)
                    }
                    .contextMenu {
                        Button("Remove", systemImage: "trash", role: .destructive) { removing = row }
                    }
                .confirmationDialog(
                    "Remove \(removing?.volume.name ?? "volume")?", isPresented: Binding(get: { removing?.id == row.id }, set: { if !$0, removing?.id == row.id { removing = nil } }),
                    titleVisibility: .visible, presenting: removing
                ) { row in
                    Button("Remove", role: .destructive) {
                        Task {
                            await feedback.run("Removing \(row.volume.name)", success: "Removed \(row.volume.name)") { () async throws(APIError) in
                                try await model.remove(row)
                            }
                        }
                    }
                } message: { row in
                    Text(row.isUnused
                        ? "Its data is deleted and can't be brought back."
                        : "Used by \(row.usedBy.formatted()). Docker refuses to remove a volume a container uses.")
                }
                }
            }
        }
        .navigationTitle("Volumes")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                MoreMenu {
                    Button("Remove Unused", systemImage: "trash", role: .destructive) { confirmPrune = true }
                    if let page = PortainerPages.url(webBase, env: env, page: "volumes") {
                        Button("Open in Portainer", systemImage: "safari") { openURL(page) }
                    }
                }
                .confirmationDialog("Remove unused volumes?", isPresented: $confirmPrune, titleVisibility: .visible) {
                    Button("Remove Unused", role: .destructive) {
                        Task {
                            feedback.begin("Removing unused volumes")
                            do throws(APIError) {
                                let result = try await model.pruneUnused()
                                feedback.succeed(PortainerPages.pruned(result, noun: "volume"))
                            } catch {
                                if error != .cancelled { feedback.fail(error) } else { feedback.dismiss() }
                            }
                        }
                    }
                } message: {
                    Text("Deletes every volume no container uses, named ones too. Their data can't be brought back.")
                }
            }
        }
        .task { await model.load() }
        .refreshable { await model.load() }
    }
}
