import Core
import LibraryManagerCore
import LibraryManagerUI
import RadarrCore
import SharedUI
import SwiftUI

struct MissingRoute: Hashable {}

/// A movie opened from Missing, so deleting it there reloads Missing.
struct MissingMovieRoute: Hashable {
    let server: UUID
    let id: Int
}

/// Wanted → Missing: monitored movies without a file, A to Z, from every ticked server.
struct MissingMoviesScreen: View {
    let sessions: [RadarrSession]

    @Environment(FeedbackCenter.self) private var feedback
    @State private var list: MissingList<Movie>
    @State private var releaseSearch: ReleaseSearchRequest?
    @State private var confirmSearchAll = false
    @State private var importTarget: RadarrSession?
    /// Pushes from the long-press menu, where a navigation link can't push.
    @Environment(\.libraryPush) private var push

    /// Passed on from the library list, so a change made from Missing shows there too.
    let onChange: (Movie, UUID) -> Void
    let onDelete: () -> Void

    /// Ticked servers that couldn't be connected to at all, named in the banner.
    let connectFailures: [ServerFailure]

    init(sessions: [RadarrSession], connectFailures: [ServerFailure] = [], onChange: @escaping (Movie, UUID) -> Void, onDelete: @escaping () -> Void) {
        self.sessions = sessions
        self.connectFailures = connectFailures
        self.onChange = onChange
        self.onDelete = onDelete
        let clients = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0.client) })
        _list = State(initialValue: MissingList(servers: sessions.map(\.tag), order: Movie.missingOrder) { server, page, size async throws(APIError) in
            guard let client = clients[server] else { throw .notFound }
            return try await client.missing(page: page, pageSize: size)
        })
    }

    private func session(for server: UUID) -> RadarrSession? {
        sessions.first { $0.id == server }
    }

    private var showsServer: Bool { sessions.count > 1 }

    var body: some View {
        LoadableView(list.state, isEmpty: { $0.isEmpty && !list.hasMore }, emptyTitle: "Nothing Missing", emptySystemImage: "checkmark.circle", retry: { await list.reload() }) { movies in
            List {
                if !(connectFailures + list.failures).isEmpty {
                    ServerFailuresBanner(failures: connectFailures + list.failures)
                }
                ForEach(movies) { movie in
                    row(movie)
                }
                MissingPagingRow(list: list)
            }
            .listStyle(.plain)
        }
        .refreshable { await list.reload() }
        .navigationTitle("Missing")
        .navigationSubtitle(list.state.value == nil ? "" : missingCount(list.totalRecords, singular: "movie", plural: "movies"))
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
                    .confirmationDialog("Search for all missing movies?", isPresented: $confirmSearchAll, titleVisibility: .visible) {
                        Button("Search All") { searchAll() }
                    } message: {
                        Text(showsServer
                            ? "Each Radarr server searches its indexers for every monitored movie without a file (\(list.totalRecords) in all). This can take a while."
                            : "Radarr searches your indexers for every monitored movie without a file (\(list.totalRecords)). This can take a while.")
                    }
            }
        }
        .navigationDestination(for: MissingMovieRoute.self) { movieScreen($0) }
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
    private func movieScreen(_ route: MissingMovieRoute) -> some View {
        if let target = session(for: route.server) {
            MovieDetailScreen(movieID: route.id, session: target, onChange: { onChange($0, route.server) }, onDelete: {
                onDelete()
                Task { await list.reload() }
            })
        }
    }

    private func row(_ served: Served<Movie>) -> some View {
        let movie = served.item
        let target = session(for: served.server.id)
        return NavigationLink(value: MissingMovieRoute(server: served.server.id, id: movie.id)) {
            HStack(spacing: 12) {
                PosterView(source: target.flatMap { CoverImages.smallPoster(movie.images, connection: $0.connection) }, width: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(MissingText.title(movie)).font(.headline).lineLimit(1)
                    if let releases = MissingText.releases(movie) {
                        Text(releases)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    if movie.isAvailable == false {
                        Text("Not available yet")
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
        .contextMenu {
            Button("Search", systemImage: "magnifyingglass") { search(served) }
            if let client = target?.client {
                Button("Interactive Search", systemImage: "list.bullet.rectangle") {
                    releaseSearch = ReleaseSearchRequest(MovieReleaseSearch(client: client, movie: movie))
                }
            }
            Button("Unmonitor", systemImage: "bookmark.slash") { unmonitor(served) }
            Button("Open Movie", systemImage: "film") { push(MissingMovieRoute(server: served.server.id, id: movie.id)) }
        }
    }

    private func search(_ served: Served<Movie>) {
        guard let client = session(for: served.server.id)?.client else { return }
        let movie = served.item
        Task {
            await feedback.search(movie.title, start: { () async throws(APIError) -> Int? in try await client.searchMovie(id: movie.id) },
                                  status: { id async throws(APIError) in try await client.commandStatus(id: id) })
        }
    }

    private func searchAll() {
        if sessions.count == 1, let client = sessions.first?.client {
            Task {
                await feedback.search("missing movies", start: { () async throws(APIError) -> Int? in try await client.searchAllMissing() },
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

    private func unmonitor(_ served: Served<Movie>) {
        guard let client = session(for: served.server.id)?.client else { return }
        let movie = served.item
        let list = list
        Task {
            await feedback.run("Unmonitoring \(movie.title)…", success: "Unmonitored \(movie.title)") { () async throws(APIError) in
                try await list.unmonitor(served.id) { () async throws(APIError) in try await client.setMovieMonitored(id: movie.id, false) }
            }
        }
    }
}
