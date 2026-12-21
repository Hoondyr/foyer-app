import Core
import LibraryManagerCore
import LibraryManagerUI
import ProwlarrCore
import SharedUI
import SwiftUI

/// Prowlarr's history from every opened server, newest first, paged, with a filter by kind.
struct ProwlarrHistoryScreen: View {
    let connections: ProwlarrConnections
    let indexers: [Served<ProwlarrIndexer>]

    @AppStorage("prowlarr.historyFilter") private var filter: ProwlarrHistoryFilter = .all
    @State private var list: MissingList<ProwlarrHistoryRecord>?
    @State private var listFilter: ProwlarrHistoryFilter?

    var body: some View {
        Group {
            if let list {
                content(list)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle("History")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu("Filter", systemImage: filter == .all ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill") {
                    Picker("Filter", selection: $filter) {
                        ForEach(ProwlarrHistoryFilter.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                }
            }
        }
        .task(id: filter) {
            if listFilter != filter || list == nil {
                let fresh = makeList(filter)
                list = fresh
                listFilter = filter
                await fresh.reload()
            }
        }
    }

    private func makeList(_ filter: ProwlarrHistoryFilter) -> MissingList<ProwlarrHistoryRecord> {
        let clients = Dictionary(connections.servers.map { ($0.tag.id, $0.client) }, uniquingKeysWith: { first, _ in first })
        let event = filter.event
        return MissingList(servers: connections.tags, order: ProwlarrHistoryRecord.newestFirst) { (server: UUID, page: Int, pageSize: Int) async throws(APIError) -> PagedRecords<ProwlarrHistoryRecord> in
            guard let client = clients[server] else { throw .cancelled }
            return try await client.history(page: page, pageSize: pageSize, event: event)
        }
    }

    private func content(_ list: MissingList<ProwlarrHistoryRecord>) -> some View {
        LoadableView(list.state, isEmpty: { $0.isEmpty && !list.hasMore }, emptyTitle: "No History", emptySystemImage: "clock.arrow.circlepath",
                     retry: { await list.reload() }) { records in
            List {
                if !list.failures.isEmpty {
                    ServerFailuresBanner(failures: list.failures)
                }
                ForEach(records) { record in
                    HistoryRecordRow(record: record.item, indexerName: name(of: record),
                                     serverName: connections.servers.count > 1 ? record.server.name : nil)
                }
                MissingPagingRow(list: list)
            }
            .listStyle(.plain)
        }
        .refreshable { await list.reload() }
    }

    private func name(of record: Served<ProwlarrHistoryRecord>) -> String? {
        indexers.first { $0.server.id == record.server.id && $0.item.id == record.item.indexerId }?.item.name
    }
}

/// One history record: the kind's icon, the grab or the search, then indexer, app and time.
struct HistoryRecordRow: View {
    let record: ProwlarrHistoryRecord
    let indexerName: String?
    let serverName: String?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: record.eventType.symbol)
                .foregroundStyle(record.eventType == .releaseGrabbed ? Color.purple : Color.secondary)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(record.title).lineLimit(2)
                Text(details).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if !record.successful {
                Image(systemName: "xmark.octagon.fill").foregroundStyle(.red).accessibilityLabel("Failed")
            }
        }
    }

    private var details: String {
        var parts: [String] = [record.eventType.title]
        if let indexerName { parts.append(indexerName) }
        if let app = record.sourceApp { parts.append(app) }
        if let results = record.results { parts.append(results == 1 ? "1 result" : "\(results) results") }
        if let serverName { parts.append(serverName) }
        parts.append(record.date.formatted(date: .abbreviated, time: .shortened))
        return parts.joined(separator: " · ")
    }
}

/// Queries, grabs and failures per indexer, then per app and per host, for each opened server.
struct ProwlarrStatsScreen: View {
    let connections: ProwlarrConnections

    @State private var state: Loadable<[ServerStats]> = .idle
    @State private var failures: [ServerFailure] = []

    var body: some View {
        LoadableView(state, isEmpty: { $0.allSatisfy { $0.stats.indexers.isEmpty } }, emptyTitle: "No Stats", emptySystemImage: "chart.bar",
                     retry: { await load() }) { servers in
            List {
                if !failures.isEmpty {
                    ServerFailuresBanner(failures: failures)
                }
                ForEach(servers) { entry in
                    let suffix = servers.count > 1 ? " · \(entry.server.name)" : ""
                    Section("Indexers\(suffix)") {
                        ForEach(entry.stats.rows) { stat in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(stat.indexerName)
                                Text("\(stat.numberOfQueries) queries · \(stat.numberOfGrabs) grabs · \(stat.numberOfRssQueries) RSS · \(stat.averageResponseTime) ms")
                                    .font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                                if stat.failures > 0 {
                                    Text(stat.failures == 1 ? "1 failure" : "\(stat.failures) failures").font(.footnote).foregroundStyle(.red)
                                }
                            }
                        }
                    }
                    usage("Apps\(suffix)", entry.stats.userAgents)
                    usage("Hosts\(suffix)", entry.stats.hosts)
                }
            }
            .listStyle(.insetGrouped)
        }
        .refreshable { await load() }
        .navigationTitle("Stats")
        .navigationBarTitleDisplayMode(.inline)
        .task { if case .idle = state { await load() } }
    }

    @ViewBuilder private func usage(_ title: String, _ rows: [UsageStatistic]) -> some View {
        if !rows.isEmpty {
            Section(title) {
                ForEach(rows, id: \.self) { row in
                    LabeledContent(row.name) {
                        Text("\(row.queries) queries · \(row.grabs) grabs").monospacedDigit()
                    }
                }
            }
        }
    }

    private func load() async {
        let previous = state.value
        state = .loading(previous: previous)
        let answers = await MultiServerLoad.perServer(connections.servers) { (server: ServerClient<any ProwlarrServicing>) async throws(APIError) -> IndexerStats in
            try await server.client.stats()
        }
        var loaded: [ServerStats] = []
        var failed: [ServerFailure] = []
        for answer in answers {
            switch answer.result {
            case let .success(stats): loaded.append(ServerStats(server: answer.server, stats: stats))
            case let .failure(error) where error != .cancelled: failed.append(ServerFailure(server: answer.server, error: error))
            case .failure: break
            }
        }
        if Task.isCancelled {
            state = .restoring(previous)
        } else if loaded.isEmpty, let first = failed.first {
            failures = []
            state = .failed(first.error, previous: previous)
        } else {
            failures = failed
            state = .loaded(loaded)
        }
    }
}

/// One server's stats.
struct ServerStats: Identifiable, Sendable {
    let server: ServerTag
    let stats: IndexerStats
    var id: UUID { server.id }
}

/// The apps Prowlarr syncs its indexers to, read-only, with Sync App Indexers.
struct ProwlarrAppsScreen: View {
    let connections: ProwlarrConnections

    @Environment(FeedbackCenter.self) private var feedback
    @State private var state: Loadable<[Served<ProwlarrApp>]> = .idle
    @State private var failures: [ServerFailure] = []

    var body: some View {
        LoadableView(state, isEmpty: \.isEmpty, emptyTitle: "No Apps", emptySystemImage: "square.stack.3d.up", retry: { await load() }) { apps in
            List {
                if !failures.isEmpty {
                    ServerFailuresBanner(failures: failures)
                }
                ForEach(apps) { app in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(app.item.name)
                        Text([app.item.implementationName, app.item.syncLevel.title].compactMap { $0 }.joined(separator: " · "))
                            .font(.subheadline).foregroundStyle(.secondary)
                        if connections.servers.count > 1 {
                            Text(app.server.name).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
        }
        .refreshable { await load() }
        .navigationTitle("Apps")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                MoreMenu {
                    Button("Sync App Indexers", systemImage: "arrow.triangle.2.circlepath") {
                        Task { await ProwlarrActions(feedback: feedback).syncApps(connections.servers) }
                    }
                    ForEach(connections.servers, id: \.tag.id) { server in
                        WebPageLink(title: connections.servers.count > 1 ? "Edit Apps on \(server.tag.name)" : "Edit Apps in Web UI",
                                    base: connections.bases[server.tag.id], path: "settings/applications")
                    }
                }
            }
        }
        .task { if case .idle = state { await load() } }
    }

    private func load() async {
        let previous = state.value
        state = .loading(previous: previous)
        do throws(APIError) {
            let result = try await MultiServerLoad.all(connections.servers) { (client: any ProwlarrServicing) async throws(APIError) -> [ProwlarrApp] in
                try await client.applications()
            }
            if result.items.isEmpty, let first = result.failures.first, result.failures.count == connections.servers.count {
                failures = []
                state = .failed(first.error, previous: previous)
                return
            }
            failures = result.failures
            state = .loaded(result.items)
        } catch {
            state = .restoring(previous)
        }
    }
}
