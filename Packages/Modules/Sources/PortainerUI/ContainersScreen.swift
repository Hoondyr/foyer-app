import Core
import PortainerCore
import SharedUI
import SwiftUI

/// One environment's containers, grouped by stack, with a filter, search and actions.
struct ContainersScreen: View {
    let title: String
    let env: Int
    /// The machine's address, for opening published ports.
    let host: String?
    let client: any PortainerServicing
    let webBase: URL?
    /// The Portainer server, for the update marks the Updates screen left behind.
    let server: UUID?

    @Environment(FeedbackCenter.self) private var feedback
    @State private var model: ContainersModel
    @State private var pending: PendingAction?

    init(title: String, env: Int, host: String?, client: any PortainerServicing, webBase: URL?, server: UUID? = nil) {
        self.title = title
        self.env = env
        self.host = host
        self.client = client
        self.webBase = webBase
        self.server = server
        _model = State(initialValue: ContainersModel(env: env, client: client))
    }

    var body: some View {
        LoadableView(model.containers, isEmpty: { $0.isEmpty }, emptyTitle: "No Containers", emptySystemImage: "shippingbox") {
            await model.load()
        } content: { _ in
            List {
                Section {
                    Picker("Show", selection: $model.filter) {
                        ForEach(ContainerFilter.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
                if model.groups.isEmpty {
                    ContentUnavailableView.search(text: model.search)
                }
                ForEach(model.groups) { group in
                    Section(group.title) {
                        ForEach(group.containers) { container in
                            // A view link, not a value link: this screen is pushed inside
                            // Home's path, and value links registered here pushed twice.
                            NavigationLink {
                                ContainerScreen(env: env, id: container.id, name: container.name, host: host, client: client, webBase: webBase, server: server) {
                                    await model.load()
                                }
                            } label: {
                                ContainerRow(container: container, hasUpdate: ImageUpdateCache.shared.hasUpdate(server: server, env: env, container: container.id))
                            }
                            .contextMenu {
                                ContainerActionButtons(container: container) { action in
                                    Task { await run(action, on: container) }
                                } ask: { pending = $0 }
                            }
                            .modifier(KillConfirmation(pending: $pending, container: container) { container in
                                await run(.kill, on: container)
                            })
                        }
                    }
                }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $model.search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Name, image or stack")
        .modifier(ContainerActionDialogs(pending: $pending) { container, pull in
            let recreated = await feedback.run("Recreating \(container.name)", success: "Recreated \(container.name)") { () async throws(APIError) in
                try await model.recreate(container, pullImage: pull)
            }
            if recreated, let server { ImageUpdateCache.shared.markStale(server: server, env: env, dropping: [container.id]) }
        } rename: { container, name in
            await feedback.run("Renaming \(container.name)", success: "Renamed to \(name)") { () async throws(APIError) in
                try await model.rename(container, to: name)
            }
        } remove: { container, volumes in
            await feedback.run("Removing \(container.name)", success: "Removed \(container.name)") { () async throws(APIError) in
                try await model.remove(container, volumes: volumes)
            }
        })
        .task { await model.load() }
        .refreshable { await model.load() }
    }

    private func run(_ action: ContainerAction, on container: DockerContainer) async {
        await feedback.run("\(action.working) \(container.name)", success: "\(action.done) \(container.name)") { () async throws(APIError) in
            try await model.perform(action, on: container)
        }
    }
}

/// Name, image and state; the stack is the section it sits in.
struct ContainerRow: View {
    let container: DockerContainer
    /// From the last update check: shows a small "Update available" line.
    var hasUpdate = false

    var body: some View {
        HStack(spacing: 10) {
            StatusDot(container.state.tint)
                .accessibilityLabel(container.state.title)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(container.name).font(.body)
                    if container.health == .unhealthy || container.failed {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.red)
                            .accessibilityLabel(container.failed ? "Failed" : "Unhealthy")
                    }
                }
                Text(container.image)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(container.status)
                    .font(.caption)
                    .foregroundStyle(container.failed || container.health == .unhealthy ? AnyShapeStyle(.red) : AnyShapeStyle(.tertiary))
                    .lineLimit(1)
                if hasUpdate {
                    Label("Update available", systemImage: "arrow.up.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.blue)
                }
            }
        }
    }
}
