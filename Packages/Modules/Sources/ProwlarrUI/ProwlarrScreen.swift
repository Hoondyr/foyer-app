import Core
import LibraryManagerCore
import LibraryManagerUI
import ProwlarrCore
import SharedUI
import SwiftUI
import UIKit

/// Prowlarr's own screen, opened from Home's Indexers card and shown as Activity's Indexers
/// switch: Search, History, Stats and Apps, then every indexer of the ticked servers.
struct ProwlarrScreen: View {
    let instances: [ServiceInstance]
    let context: ServiceContext
    /// Activity's switch row, put first in every state; with it the screen sets no title of its own.
    var header: AnyView?

    @AppStorage("prowlarr.tickedInstances") private var tickedRaw = ""
    @AppStorage("prowlarr.indexerSort") private var sort: IndexerSort = .name
    @AppStorage("prowlarr.indexerFilter") private var filter: IndexerFilter = .all
    @Environment(AppEnvironment.self) private var environment
    @Environment(FeedbackCenter.self) private var feedback
    @State private var connections = ProwlarrConnections()
    @State private var model: IndexerListModel?
    @State private var connectError: APIError?
    @State private var deleting: ServedID?

    private var tickedIDs: [UUID] {
        ServerTicks.resolve(saved: tickedRaw, legacy: "", available: instances.map(\.id))
    }

    private var ticked: [ServiceInstance] {
        let ids = tickedIDs
        return instances.filter { ids.contains($0.id) }
    }

    private var loadKey: [InstanceLoadKey] {
        ticked.map { InstanceLoadKey(instance: $0, revision: environment.instances.revision, route: environment.routeRevision(for: $0.id)) }
    }

    var body: some View {
        titled(Group {
            if let model {
                content(model)
            } else if let connectError {
                pending(ContentUnavailableView(ticked.count == 1 ? "Can't Open \(ticked[0].name)" : "Can't Open Servers",
                                               systemImage: "exclamationmark.triangle", description: Text(connectError.userMessage)))
            } else {
                pending(ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity))
            }
        })
        .toolbar { toolbar }
        .task(id: loadKey) { await connect() }
    }

    @ViewBuilder private func titled(_ view: some View) -> some View {
        if header == nil {
            view.navigationTitle("Prowlarr").navigationBarTitleDisplayMode(.inline)
        } else {
            view
        }
    }

    /// A state with nothing loaded yet: under Activity's switch row, so it can still be switched.
    @ViewBuilder private func pending(_ view: some View) -> some View {
        if let header {
            List {
                header
                view.frame(minHeight: 240).listRowBackground(Color.clear)
            }
            .listStyle(.insetGrouped)
        } else {
            view
        }
    }

    private func connect() async {
        let opened = await ProwlarrConnections.open(ticked, context: context)
        if Task.isCancelled { return }
        connections = opened
        guard !opened.servers.isEmpty else {
            model = nil
            connectError = opened.failures.first?.error
            return
        }
        connectError = nil
        let fresh = IndexerListModel(servers: opened.servers)
        fresh.sort = sort
        fresh.filter = filter
        model = fresh
        await fresh.load()
    }

    @ViewBuilder private func content(_ model: IndexerListModel) -> some View {
        if model.state.value == nil, header != nil {
            switch model.state {
            case let .failed(error, _):
                pending(ContentUnavailableView {
                    Label("Couldn't Load", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(error.userMessage)
                } actions: {
                    Button("Try Again") { Task { await model.load() } }.buttonStyle(.borderedProminent)
                })
            default:
                pending(ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity))
            }
        } else {
            loaded(model)
        }
    }

    private func loaded(_ model: IndexerListModel) -> some View {
        LoadableView(model.state, isEmpty: { _ in false }, emptyTitle: "No Indexers", retry: { await model.load() }) { _ in
            List {
                if let header { header }
                if !(connections.failures + model.failures).isEmpty {
                    ServerFailuresBanner(failures: connections.failures + model.failures)
                }
                Section {
                    NavigationLink {
                        ProwlarrSearchScreen(connections: connections, indexers: model.state.value ?? [])
                    } label: {
                        Label("Search", systemImage: "magnifyingglass")
                    }
                    NavigationLink {
                        ProwlarrHistoryScreen(connections: connections, indexers: model.state.value ?? [])
                    } label: {
                        Label("History", systemImage: "clock.arrow.circlepath")
                    }
                    NavigationLink {
                        ProwlarrStatsScreen(connections: connections)
                    } label: {
                        Label("Stats", systemImage: "chart.bar")
                    }
                    NavigationLink {
                        ProwlarrAppsScreen(connections: connections)
                    } label: {
                        Label("Apps", systemImage: "square.stack.3d.up")
                    }
                }
                indexerSection(model)
            }
            .listStyle(.insetGrouped)
        }
        .refreshable { await model.load() }
        .onChange(of: sort) { model.sort = sort }
        .onChange(of: filter) { model.filter = filter }
    }

    @ViewBuilder private func indexerSection(_ model: IndexerListModel) -> some View {
        let rows = model.visible
        Section {
            if (model.state.value ?? []).isEmpty {
                ContentUnavailableView {
                    Label("No Indexers", systemImage: "magnifyingglass.circle")
                } description: {
                    Text("Add indexers in Prowlarr's web UI.")
                } actions: {
                    WebPageLink(title: "Open in Web UI", base: connections.servers.first.flatMap { connections.bases[$0.tag.id] })
                }
            } else if rows.isEmpty {
                ContentUnavailableView {
                    Label(FilterEmptyText.title, systemImage: "line.3.horizontal.decrease.circle")
                } description: {
                    Text(FilterEmptyText.description(items: "indexers", filter: filter.title))
                } actions: {
                    Button("Show All") { filter = .all }
                }
            } else {
                ForEach(rows) { row in
                    NavigationLink {
                        IndexerScreen(id: row.id, model: model, connections: connections)
                    } label: {
                        IndexerRow(row: row, state: model.state(of: row), showsServer: connections.servers.count > 1)
                    }
                    .contextMenu { IndexerActions(row: row, model: model, base: connections.bases[row.server.id], deleting: $deleting) }
                    .confirmationDialog("Delete \(row.item.name)?", isPresented: deleteBinding(row.id), titleVisibility: .visible) {
                        Button("Delete", role: .destructive) { Task { await IndexerActions.delete(row, model: model, feedback: feedback) } }
                    } message: {
                        Text("Prowlarr stops using it and removes it from the apps it syncs to.")
                    }
                }
            }
        } header: {
            if let all = model.state.value, !all.isEmpty { Text("Indexers (\(rows.count))") }
        }
    }

    private func deleteBinding(_ id: ServedID) -> Binding<Bool> {
        Binding(get: { deleting == id }, set: { if !$0 { deleting = nil } })
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if instances.count > 1 {
            ToolbarItem(placement: .topBarLeading) {
                ServerTickMenu(instances: instances, ticked: tickedIDs) { tickedRaw = ServerTicks.encode($0) }
            }
        }
        if let model {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Test All Indexers", systemImage: "testtube.2") {
                    Task { await ProwlarrActions(feedback: feedback).testAll(model) }
                }
                Menu("Sort and Filter", systemImage: filter == .all ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill") {
                    Picker("Sort", selection: $sort) {
                        ForEach(IndexerSort.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    Picker("Filter", selection: $filter) {
                        ForEach(IndexerFilter.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                }
                MoreMenu {
                    Button("Sync App Indexers", systemImage: "arrow.triangle.2.circlepath") {
                        Task { await ProwlarrActions(feedback: feedback).syncApps(connections.servers) }
                    }
                    ForEach(connections.servers, id: \.tag.id) { server in
                        WebPageLink(title: connections.servers.count > 1 ? "Open \(server.tag.name)" : "Open in Web UI", base: connections.bases[server.tag.id])
                    }
                }
            }
        }
    }
}

/// One indexer: a status dot, its name, protocol, privacy and priority, and why it's off.
struct IndexerRow: View {
    let row: Served<ProwlarrIndexer>
    let state: IndexerState
    let showsServer: Bool

    var body: some View {
        HStack(spacing: 12) {
            StatusDot(color)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.item.name)
                Text("\(row.item.protocol.title) · \(row.item.privacy.title) · Priority \(row.item.priority)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if let line = state.line(now: .now) {
                    Text(line).font(.footnote).foregroundStyle(state.isFailing ? .red : .secondary)
                }
                if showsServer {
                    Text(row.server.name).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var color: Color {
        switch state {
        case .working: .green
        case .disabled: .gray
        case .failing: .red
        }
    }
}

/// An indexer's actions, for its long-press menu and its screen's More menu.
struct IndexerActions: View {
    let row: Served<ProwlarrIndexer>
    let model: IndexerListModel
    let base: URL?
    @Binding var deleting: ServedID?
    @Environment(FeedbackCenter.self) private var feedback

    var body: some View {
        Button("Test", systemImage: "testtube.2") {
            Task {
                _ = await feedback.run("Testing \(row.item.name)…", success: "\(row.item.name) passed") { () async throws(APIError) in
                    try await model.test(row.id)
                }
            }
        }
        if row.item.enable {
            Button("Disable", systemImage: "circle.slash") { toggle(false) }
        } else {
            Button("Enable", systemImage: "checkmark.circle") { toggle(true) }
        }
        WebPageLink(title: "Open in Web UI", base: base)
        Button("Copy Name", systemImage: "doc.on.doc") { UIPasteboard.general.string = row.item.name }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { deleting = row.id }
    }

    private func toggle(_ on: Bool) {
        let name = row.item.name
        Task {
            _ = await feedback.run(on ? "Enabling \(name)…" : "Disabling \(name)…", success: on ? "Enabled \(name)" : "Disabled \(name)") { () async throws(APIError) in
                try await model.setEnabled(row.id, on)
            }
        }
    }

    static func delete(_ row: Served<ProwlarrIndexer>, model: IndexerListModel, feedback: FeedbackCenter) async {
        _ = await feedback.run("Deleting \(row.item.name)…", success: "Deleted \(row.item.name)") { () async throws(APIError) in
            try await model.delete(row.id)
        }
    }
}
