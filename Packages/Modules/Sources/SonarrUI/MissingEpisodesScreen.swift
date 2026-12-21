import Core
import LibraryManagerCore
import LibraryManagerUI
import SharedUI
import SonarrCore
import SwiftUI

struct MissingRoute: Hashable {}

/// A series opened from Missing, so deleting it there reloads Missing.
struct MissingSeriesRoute: Hashable {
    let server: UUID
    let id: Int
}

/// Wanted → Missing: monitored episodes without a file, newest air date first, from every
/// ticked server.
struct MissingEpisodesScreen: View {
    let sessions: [SonarrSession]

    @Environment(FeedbackCenter.self) private var feedback
    @State private var list: MissingList<Episode>
    @State private var releaseSearch: ReleaseSearchRequest?
    @State private var confirmSearchAll = false
    @State private var importTarget: SonarrSession?
    /// Pushes from the long-press menu, where a navigation link can't push.
    @Environment(\.libraryPush) private var push

    /// Passed on from the library list, so a change made from Missing shows there too.
    let onChange: (Series, UUID) -> Void
    let onDelete: () -> Void

    /// Ticked servers that couldn't be connected to at all, named in the banner.
    let connectFailures: [ServerFailure]

    init(sessions: [SonarrSession], connectFailures: [ServerFailure] = [], onChange: @escaping (Series, UUID) -> Void, onDelete: @escaping () -> Void) {
        self.sessions = sessions
        self.connectFailures = connectFailures
        self.onChange = onChange
        self.onDelete = onDelete
        let clients = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0.client) })
        _list = State(initialValue: MissingList(servers: sessions.map(\.tag), order: Episode.missingOrder) { server, page, size async throws(APIError) in
            guard let client = clients[server] else { throw .notFound }
            return try await client.missing(page: page, pageSize: size)
        })
    }

    private func session(for server: UUID) -> SonarrSession? {
        sessions.first { $0.id == server }
    }

    private var showsServer: Bool { sessions.count > 1 }

    var body: some View {
        LoadableView(list.state, isEmpty: { $0.isEmpty && !list.hasMore }, emptyTitle: "Nothing Missing", emptySystemImage: "checkmark.circle", retry: { await list.reload() }) { episodes in
            List {
                if !(connectFailures + list.failures).isEmpty {
                    ServerFailuresBanner(failures: connectFailures + list.failures)
                }
                ForEach(episodes) { episode in
                    row(episode)
                }
                MissingPagingRow(list: list)
            }
            .listStyle(.plain)
        }
        .refreshable { await list.reload() }
        .navigationTitle("Missing")
        .navigationSubtitle(list.state.value == nil ? "" : missingCount(list.totalRecords, singular: "episode", plural: "episodes"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if sessions.count > 1 {
                    Menu("Manual Import", systemImage: "tray.and.arrow.down") {
                        ForEach(sessions) { target in
                            Button(target.instance.name) { importTarget = target }
                        }
                    }
                } else {
                    Button("Manual Import", systemImage: "tray.and.arrow.down") { importTarget = sessions.first }
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Search All", systemImage: "magnifyingglass") { confirmSearchAll = true }
                    .disabled(list.totalRecords == 0)
                    // Hung on the button, so the question points at it rather than the top of the screen.
                    .confirmationDialog("Search for all missing episodes?", isPresented: $confirmSearchAll, titleVisibility: .visible) {
                        Button("Search All") { searchAll() }
                    } message: {
                        Text(showsServer
                            ? "Each Sonarr server searches its indexers for every monitored episode without a file (\(list.totalRecords) in all). This can take a while."
                            : "Sonarr searches your indexers for every monitored episode without a file (\(list.totalRecords)). This can take a while.")
                    }
            }
        }
        .navigationDestination(for: MissingSeriesRoute.self) { seriesScreen($0) }
        .sheet(item: $releaseSearch) { InteractiveSearchScreen(search: $0.search) }
        .sheet(item: $importTarget) { target in
            let client = target.client
            ImportFolderSheet(serviceName: target.instance.name, instanceID: target.instance.id, onImported: { Task { await list.reload() } }) {
                () async throws(APIError) -> any ManualImporting in client.manualImporter()
            }
        }
        .task {
            if case .idle = list.state { await list.reload() }
        }
    }

    @ViewBuilder
    private func seriesScreen(_ route: MissingSeriesRoute) -> some View {
        if let target = session(for: route.server) {
            SeriesDetailScreen(seriesID: route.id, session: target, onChange: { onChange($0, route.server) }, onDelete: {
                onDelete()
                Task { await list.reload() }
            })
        }
    }

    /// Rows link to their series; an episode whose series is gone has nothing to open.
    @ViewBuilder private func row(_ served: Served<Episode>) -> some View {
        let episode = served.item
        if episode.series != nil {
            NavigationLink(value: MissingSeriesRoute(server: served.server.id, id: episode.seriesId)) { rowContent(served) }
                .contextMenu { menu(served) }
        } else {
            rowContent(served)
                .contextMenu { menu(served) }
        }
    }

    private func rowContent(_ served: Served<Episode>) -> some View {
        let episode = served.item
        let connection = session(for: served.server.id)?.connection
        return HStack(spacing: 12) {
            PosterView(source: episode.series.flatMap { series in connection.flatMap { CoverImages.smallPoster(series.images, connection: $0) } }, width: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(episode.series?.title ?? "Unknown Series").font(.headline).lineLimit(1)
                Text(episodeLabel(season: episode.seasonNumber, episode: episode.episodeNumber, title: episode.title))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let aired = episode.airDateUtc {
                    Text("Aired \(aired.formatted(date: .abbreviated, time: .omitted))")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if showsServer {
                    ServerNameLabel(name: served.server.name)
                }
            }
            Spacer(minLength: 0)
            Button("Search", systemImage: "magnifyingglass") { search(served) }
                .rowIconButton()
        }
    }

    @ViewBuilder private func menu(_ served: Served<Episode>) -> some View {
        let episode = served.item
        Button("Search", systemImage: "magnifyingglass") { search(served) }
        if let series = episode.series, let client = session(for: served.server.id)?.client {
            Button("Interactive Search", systemImage: "list.bullet.rectangle") {
                releaseSearch = ReleaseSearchRequest(EpisodeReleaseSearch(client: client, series: series, episode: episode))
            }
        }
        Button("Unmonitor", systemImage: "bookmark.slash") { unmonitor(served) }
        if episode.series != nil {
            Button("Open Series", systemImage: "tv") { push(MissingSeriesRoute(server: served.server.id, id: episode.seriesId)) }
        }
    }

    private func code(_ episode: Episode) -> String {
        String(format: "S%02dE%02d", episode.seasonNumber, episode.episodeNumber)
    }

    private func search(_ served: Served<Episode>) {
        guard let client = session(for: served.server.id)?.client else { return }
        let episode = served.item
        Task {
            await feedback.search(searchLabel(episode), start: { () async throws(APIError) -> Int? in try await client.searchEpisodes(ids: [episode.id]) },
                                  status: { id async throws(APIError) in try await client.commandStatus(id: id) })
        }
    }

    /// "Severance S02E05" in the banner, or the code alone when the series is gone.
    private func searchLabel(_ episode: Episode) -> String {
        episode.series.map { "\($0.title) \(code(episode))" } ?? code(episode)
    }

    private func searchAll() {
        if sessions.count == 1, let client = sessions.first?.client {
            Task {
                await feedback.search("missing episodes", start: { () async throws(APIError) -> Int? in try await client.searchAllMissing() },
                                      status: { id async throws(APIError) in try await client.commandStatus(id: id) })
            }
            return
        }
        // Several servers: start each one's search and say which started.
        let servers = sessions.map { ServerClient(tag: $0.tag, client: $0.client) }
        Task {
            feedback.tap()
            let outcome = await MultiServerLoad.each(servers, ids: Set(servers.map { ServedID(server: $0.tag.id, item: 0) })) { client, _ async throws(APIError) in
                _ = try await client.searchAllMissing()
            }
            feedback.report(outcome, verb: "Started search on", singular: "server", plural: "servers")
        }
    }

    private func unmonitor(_ served: Served<Episode>) {
        guard let client = session(for: served.server.id)?.client else { return }
        let episode = served.item
        let list = list
        Task {
            await feedback.run("Unmonitoring \(code(episode))…", success: "Unmonitored \(code(episode))") { () async throws(APIError) in
                try await list.unmonitor(served.id) { () async throws(APIError) in try await client.setEpisodesMonitored(ids: [episode.id], false) }
            }
        }
    }
}
