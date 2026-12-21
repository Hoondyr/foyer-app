import Core
import LibraryManagerCore
import ProwlarrCore
import SharedUI
import SwiftUI
import UIKit

/// Searches every indexer of the opened servers at once, with categories, indexers and sort
/// in Sort and Filter, and grabs a result to Prowlarr's download client.
struct ProwlarrSearchScreen: View {
    let connections: ProwlarrConnections
    /// The servers' indexers, for the indexer choice.
    let indexers: [Served<ProwlarrIndexer>]

    @Environment(FeedbackCenter.self) private var feedback
    @AppStorage("prowlarr.releaseSort") private var sort: ProwlarrReleaseSort = .seeders
    @State private var model: ProwlarrSearchModel?
    @State private var running: Task<Void, Never>?

    var body: some View {
        Group {
            if let model {
                results(model)
            } else {
                Color.clear
            }
        }
        .navigationTitle("Search")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if model == nil {
                let fresh = ProwlarrSearchModel(servers: connections.servers)
                fresh.sort = sort
                model = fresh
            }
        }
        .onDisappear { running?.cancel() }
    }

    private func results(_ model: ProwlarrSearchModel) -> some View {
        @Bindable var bindable = model
        return content(model)
            .searchable(text: $bindable.query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search Indexers")
            .onSubmit(of: .search) { start(model) }
            .refreshable { await model.search() }
            .onChange(of: sort) { model.sort = sort }
            .toolbar {
                ToolbarItem(placement: .primaryAction) { filterMenu(model) }
            }
    }

    @ViewBuilder private func content(_ model: ProwlarrSearchModel) -> some View {
        switch model.state {
        case .idle:
            ContentUnavailableView("Search Indexers", systemImage: "magnifyingglass",
                                   description: Text("Searches every enabled indexer at once."))
        case .loading(.none):
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case let .failed(error, .none):
            ContentUnavailableView {
                Label("Couldn't Search", systemImage: "exclamationmark.triangle")
            } description: {
                Text(error.userMessage)
            } actions: {
                Button("Try Again") { start(model) }.buttonStyle(.borderedProminent)
            }
        default:
            if model.results.isEmpty, case .loading = model.state {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.results.isEmpty {
                ContentUnavailableView.search(text: model.query)
            } else {
                List {
                    if !model.failures.isEmpty {
                        ServerFailuresBanner(failures: model.failures)
                    }
                    if case let .failed(error, _) = model.state {
                        Label("Couldn't Search: \(error.userMessage)", systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                    ForEach(model.results) { row in
                        ReleaseRow(row: row, showsServer: connections.servers.count > 1) { grab(row, model: model) }
                            .contextMenu {
                                Button("Grab", systemImage: "arrow.down.circle") { grab(row, model: model) }
                                if let info = row.release.infoUrl {
                                    Link(destination: info) { Label("Open Info Page", systemImage: "safari") }
                                }
                                Button("Copy Title", systemImage: "doc.on.doc") { UIPasteboard.general.string = row.release.title }
                            }
                    }
                }
                .listStyle(.plain)
                .overlay(alignment: .top) {
                    if case .loading = model.state { ProgressView().padding(8) }
                }
            }
        }
    }

    private func start(_ model: ProwlarrSearchModel) {
        running?.cancel()
        running = Task { await model.search() }
    }

    private func grab(_ row: ServedRelease, model: ProwlarrSearchModel) {
        Task {
            _ = await feedback.run("Grabbing \(row.release.title)…", success: "Grabbed \(row.release.title)") { () async throws(APIError) in
                try await model.grab(row)
            }
        }
    }

    private func filterMenu(_ model: ProwlarrSearchModel) -> some View {
        let filtered = !model.categories.isEmpty || model.indexerIDs.values.contains { !$0.isEmpty }
        return Menu("Sort and Filter", systemImage: filtered ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle") {
            Picker("Sort", selection: $sort) {
                ForEach(ProwlarrReleaseSort.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Menu("Categories") {
                Button("All Categories", systemImage: model.categories.isEmpty ? "checkmark.circle" : "circle") { model.categories = [] }
                ForEach(SearchCategory.allCases, id: \.self) { category in
                    Toggle(category.title, isOn: Binding(
                        get: { model.categories.contains(category) },
                        set: { if $0 { model.categories.insert(category) } else { model.categories.remove(category) } }
                    ))
                }
            }
            Menu("Indexers") {
                Button("All Indexers", systemImage: model.indexerIDs.values.allSatisfy(\.isEmpty) ? "checkmark.circle" : "circle") {
                    model.indexerIDs = [:]
                }
                ForEach(enabledIndexers) { row in
                    Toggle(connections.servers.count > 1 ? "\(row.item.name) (\(row.server.name))" : row.item.name, isOn: Binding(
                        get: { model.indexerIDs[row.server.id]?.contains(row.item.id) == true },
                        set: { on in
                            var picked = model.indexerIDs[row.server.id] ?? []
                            if on { picked.insert(row.item.id) } else { picked.remove(row.item.id) }
                            model.indexerIDs[row.server.id] = picked
                        }
                    ))
                }
            }
        }
    }

    private var enabledIndexers: [Served<ProwlarrIndexer>] {
        indexers.filter(\.item.enable).sorted { $0.item.name.localizedStandardCompare($1.item.name) == .orderedAscending }
    }
}

/// The search opened straight from Home: opens the servers and their indexers first.
struct ProwlarrSearchLoader: View {
    let instances: [ServiceInstance]
    let context: ServiceContext

    @State private var opened: (connections: ProwlarrConnections, indexers: [Served<ProwlarrIndexer>])?
    @State private var error: APIError?

    var body: some View {
        Group {
            if let opened {
                ProwlarrSearchScreen(connections: opened.connections, indexers: opened.indexers)
            } else if let error {
                ContentUnavailableView("Can't Open Prowlarr", systemImage: "exclamationmark.triangle", description: Text(error.userMessage))
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle("Search")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard case .none = opened else { return }
            let connections = await ProwlarrConnections.open(instances, context: context)
            guard !connections.servers.isEmpty else {
                error = connections.failures.first?.error
                return
            }
            // The indexer choice is optional; a failure here still opens the search.
            let model = IndexerListModel(servers: connections.servers)
            await model.load()
            opened = (connections, model.state.value ?? [])
        }
    }
}

/// One result: the title, then indexer, size, age and seeders or grabs, with Grab on the right.
struct ReleaseRow: View {
    let row: ServedRelease
    let showsServer: Bool
    let grab: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.release.title).lineLimit(2)
                Text(details).font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                if showsServer {
                    Text(row.server.name).font(.footnote).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            Button("Grab", systemImage: "arrow.down.circle", action: grab)
                .rowIconButton()
                .frame(minWidth: 44, minHeight: 44)
        }
    }

    private var details: String {
        let release = row.release
        var parts = [release.indexer, release.size.formatted(.byteCount(style: .file))]
        if let date = release.publishDate { parts.append(date.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated))) }
        if release.protocol == .torrent {
            parts.append("↑\(release.seeders ?? 0) ↓\(release.leechers ?? 0)")
        } else if let grabs = release.grabs {
            parts.append(grabs == 1 ? "1 grab" : "\(grabs) grabs")
        }
        return parts.joined(separator: " · ")
    }
}
