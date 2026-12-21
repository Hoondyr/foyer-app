import Core
import LibraryManagerCore
import LibraryManagerUI
import LidarrCore
import SharedUI
import SwiftUI

struct MissingRoute: Hashable {}

/// An album opened from Missing, so a change there reloads Missing.
struct MissingAlbumRoute: Hashable {
    let server: UUID
    let id: Int
}

/// Wanted → Missing: monitored albums without files, newest release first, from every ticked server.
struct MissingAlbumsScreen: View {
    let sessions: [LidarrSession]
    /// Ticked servers that couldn't be connected to at all, named in the banner.
    let connectFailures: [ServerFailure]

    @Environment(FeedbackCenter.self) private var feedback
    @State private var list: MissingList<Album>
    @State private var releaseSearch: ReleaseSearchRequest?
    @State private var confirmSearchAll = false
    @State private var importTarget: LidarrSession?
    /// Pushes from the long-press menu, where a navigation link can't push.
    @Environment(\.libraryPush) private var push

    init(sessions: [LidarrSession], connectFailures: [ServerFailure] = []) {
        self.sessions = sessions
        self.connectFailures = connectFailures
        _list = State(initialValue: LidarrMissing.list(servers: sessions.map { ServerClient<any LidarrServicing>(tag: $0.tag, client: $0.client) }))
    }

    private func session(for server: UUID) -> LidarrSession? {
        sessions.first { $0.id == server }
    }

    private var showsServer: Bool { sessions.count > 1 }

    var body: some View {
        LoadableView(list.state, isEmpty: { $0.isEmpty && !list.hasMore }, emptyTitle: "Nothing Missing", emptySystemImage: "checkmark.circle", retry: { await list.reload() }) { albums in
            List {
                if !(connectFailures + list.failures).isEmpty {
                    ServerFailuresBanner(failures: connectFailures + list.failures)
                }
                ForEach(albums) { album in
                    row(album)
                }
                MissingPagingRow(list: list)
            }
            .listStyle(.plain)
        }
        .refreshable { await list.reload() }
        .navigationTitle("Missing")
        .navigationSubtitle(list.state.value == nil ? "" : missingCount(list.totalRecords, singular: "album", plural: "albums"))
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
                    .confirmationDialog("Search for all missing albums?", isPresented: $confirmSearchAll, titleVisibility: .visible) {
                        Button("Search All") { searchAll() }
                    } message: {
                        Text(showsServer
                            ? "Each Lidarr server searches its indexers for every monitored album without files (\(list.totalRecords) in all). This can take a while."
                            : "Lidarr searches your indexers for every monitored album without files (\(list.totalRecords)). This can take a while.")
                    }
            }
        }
        .navigationDestination(for: MissingAlbumRoute.self) { albumScreen($0) }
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
    private func albumScreen(_ route: MissingAlbumRoute) -> some View {
        if let target = session(for: route.server) {
            AlbumDetailScreen(albumID: route.id, session: target, onChange: { _ in Task { await list.reload() } })
        }
    }

    private func row(_ served: Served<Album>) -> some View {
        let album = served.item
        let target = session(for: served.server.id)
        return NavigationLink(value: MissingAlbumRoute(server: served.server.id, id: album.id)) {
            HStack(spacing: 12) {
                PosterView(source: target.flatMap { LidarrCovers.albumCover(album, connection: $0.connection) }, width: 44, aspectRatio: 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(LidarrMissing.title(album)).font(.headline).lineLimit(2)
                    Text(details(album))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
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
                    releaseSearch = ReleaseSearchRequest(AlbumReleaseSearch(client: client, album: album))
                }
            }
            Button("Unmonitor", systemImage: "bookmark.slash") { unmonitor(served) }
            Button("Open Album", systemImage: "square.stack") { push(MissingAlbumRoute(server: served.server.id, id: album.id)) }
        }
    }

    /// "11 Aug 2017 · Album · 0 of 14 tracks".
    private func details(_ album: Album) -> String {
        var parts: [String] = []
        if let date = album.releaseDate { parts.append(date.formatted(date: .abbreviated, time: .omitted)) }
        if let type = album.albumType { parts.append(type) }
        if let stats = album.statistics, stats.trackCount > 0 { parts.append("\(stats.trackFileCount) of \(stats.trackCount) tracks") }
        return parts.joined(separator: " · ")
    }

    private func search(_ served: Served<Album>) {
        guard let client = session(for: served.server.id)?.client else { return }
        let album = served.item
        Task {
            await feedback.search(album.title, start: { () async throws(APIError) -> Int? in try await client.searchAlbums(ids: [album.id]) },
                                  status: { id async throws(APIError) in try await client.commandStatus(id: id) })
        }
    }

    private func searchAll() {
        if sessions.count == 1, let client = sessions.first?.client {
            Task {
                await feedback.search("missing albums", start: { () async throws(APIError) -> Int? in try await client.searchAllMissing() },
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

    private func unmonitor(_ served: Served<Album>) {
        guard let client = session(for: served.server.id)?.client else { return }
        let album = served.item
        let list = list
        Task {
            await feedback.run("Unmonitoring \(album.title)…", success: "Unmonitored \(album.title)") { () async throws(APIError) in
                try await list.unmonitor(served.id) { () async throws(APIError) in try await client.setAlbumsMonitored(ids: [album.id], false) }
            }
        }
    }
}
