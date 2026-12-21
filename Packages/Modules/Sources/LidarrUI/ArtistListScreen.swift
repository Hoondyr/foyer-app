import Core
import LibraryManagerCore
import LibraryManagerUI
import LidarrCore
import SharedUI
import SwiftUI

/// The Music section: every ticked Lidarr server's artists as one list or grid.
struct ArtistListScreen: View {
    let sessions: [LidarrSession]
    /// Ticked servers that couldn't be connected to.
    let connectFailures: [ServerFailure]

    @State private var model: ArtistLibraryModel
    @AppStorage("lidarr.filter") private var filter: ArtistFilterOption = .all
    @AppStorage("lidarr.sort") private var sort: ArtistSortOption = .name
    // One setting for every Library section.
    @AppStorage("library.layout") private var layout: LibraryLayout = .list
    @State private var pendingDelete: Served<Artist>?
    @State private var successTick = 0
    @Environment(FeedbackCenter.self) private var feedback
    @State private var addTarget: LidarrSession?
    @State private var justAdded: ArtistRoute?
    @State private var bulkSheet: ArtistBulkSheet?
    @State private var pendingRoot: String?
    @State private var askMove = false
    @Environment(\.librarySwitch) private var librarySwitch
    @Environment(\.isLibrarySectionActive) private var isLibrarySectionActive
    @Environment(\.libraryPopToRoot) private var popToRoot
    /// Asks the root to try the servers that couldn't be reached again.
    @Environment(\.retryServerConnections) private var retryConnections
    @State private var searchPresented = false

    init(sessions: [LidarrSession], connectFailures: [ServerFailure] = []) {
        self.sessions = sessions
        self.connectFailures = connectFailures
        _model = State(initialValue: ArtistLibraryModel(servers: sessions.map { ServerClient<any LidarrServicing>(tag: $0.tag, client: $0.client) }))
    }

    private func session(for server: UUID) -> LidarrSession? {
        sessions.first { $0.id == server }
    }

    /// Server names show on rows and cards only when several servers are ticked.
    private var showsServer: Bool { sessions.count > 1 }

    private var failures: [ServerFailure] { connectFailures + model.failures }

    /// The one server the picks are on, for profiles, folder and tags. nil with several.
    private var selectedSession: LidarrSession? {
        let servers = model.selectedServers
        guard servers.count == 1, let server = servers.first else { return nil }
        return session(for: server)
    }

    /// No rows yet and the first load is running.
    private var isFirstLoad: Bool {
        switch model.state {
        case .idle, .loading(.none): true
        default: false
        }
    }

    var body: some View {
        Group {
            if isFirstLoad {
                // The list itself (just the switch row) with a spinner, so nothing jumps when rows arrive.
                content.overlay { ProgressView() }
            } else {
                LoadableView(model.state, isEmpty: { $0.isEmpty }, emptyTitle: "No Artists", emptySystemImage: "music.note", retry: { await model.load() }) { _ in
                    content.overlay {
                        if model.visible.isEmpty, !model.query.isEmpty {
                            ContentUnavailableView.search(text: model.query)
                        } else if model.visible.isEmpty, filter != .all {
                            ContentUnavailableView {
                                Label(FilterEmptyText.title, systemImage: "line.3.horizontal.decrease.circle")
                            } description: {
                                Text(FilterEmptyText.description(items: "artists", filter: filter.title))
                            } actions: {
                                Button("Show All") { filter = .all }
                            }
                        }
                    }
                }
            }
        }
        // Failed or empty: the switch sits above, so the user can always switch away.
        .librarySwitchInset(!isFirstLoad && (model.state.value?.isEmpty ?? true))
        .searchable(text: $model.query, isPresented: $searchPresented, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search Artists")
        .refreshable {
            if !connectFailures.isEmpty { retryConnections() }
            await model.load()
        }
        .navigationTitle("Music")
        .navigationSubtitle(model.selection.isSelecting ? "\(model.selection.ids.count) selected" : "")
        // The slim Edit / Delete bar takes the tab bar's place while selecting, as in Photos.
        .toolbar(model.selection.isSelecting ? .hidden : .automatic, for: .tabBar)
        .navigationDestination(for: ArtistRoute.self) { route in detail(route) }
        .navigationDestination(item: $justAdded) { route in detail(route) }
        .navigationDestination(for: MissingRoute.self) { _ in
            MissingAlbumsScreen(sessions: sessions, connectFailures: connectFailures)
                .popsOnLibraryReselect()
        }
        .sheet(item: $addTarget) { target in
            AddArtistScreen(session: target) { artist in
                model.insert(artist, on: target.tag)
                justAdded = ArtistRoute(server: target.id, id: artist.id)
            }
        }
        .toolbar {
            if model.selection.isSelecting {
                ToolbarItem(placement: .primaryAction) {
                    let allShown = model.visible.allSatisfy { model.selection.ids.contains($0.id) } && !model.visible.isEmpty
                    Button(allShown ? "Deselect All" : "Select All") {
                        if allShown { model.selection.ids.subtract(model.visible.map(\.id)) } else { model.selectAllVisible() }
                    }
                }
                ToolbarItem(placement: .bottomBar) {
                    BulkEditMenu(count: model.selection.ids.count, isRunning: model.isBulkRunning) {
                        Button("Monitor", systemImage: "bookmark") { applyEdit(ArtistBulkEdit(monitored: true)) }
                        Button("Unmonitor", systemImage: "bookmark.slash") { applyEdit(ArtistBulkEdit(monitored: false)) }
                        BulkServerSection(isOneServer: selectedSession != nil) {
                            Button("Quality Profile", systemImage: "slider.horizontal.3") { bulkSheet = .profile }
                            Button("Metadata Profile", systemImage: "square.stack") { bulkSheet = .metadataProfile }
                            Button("Root Folder", systemImage: "folder") { bulkSheet = .rootFolder }
                            Button("Tags", systemImage: "tag") { bulkSheet = .tags }
                        }
                        Button("Monitor New Albums", systemImage: "calendar.badge.plus") { bulkSheet = .newAlbums }
                    }
                    // Hung on the Edit menu, so the question points at it rather than the top of the screen.
                    .confirmationDialog("Move files to the new folder?", isPresented: $askMove, titleVisibility: .visible) {
                        Button("Move") { if let root = pendingRoot { applyEdit(ArtistBulkEdit(rootFolderPath: root, moveFiles: true)) }; pendingRoot = nil }
                        Button("Don't Move") { if let root = pendingRoot { applyEdit(ArtistBulkEdit(rootFolderPath: root, moveFiles: false)) }; pendingRoot = nil }
                        Button("Cancel", role: .cancel) { pendingRoot = nil }
                    }
                }
                ToolbarSpacer(.flexible, placement: .bottomBar)
                ToolbarItem(placement: .bottomBar) {
                    BulkDeleteButton(count: model.selection.ids.count, isRunning: model.isBulkRunning) { bulkSheet = .delete }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Done") { withAnimation { model.selection.end() } }
                }
            } else {
            ToolbarItem(placement: .topBarLeading) {
                NavigationLink(value: MissingRoute()) {
                    Label("Missing", systemImage: "exclamationmark.magnifyingglass")
                }
            }
            ToolbarItem(placement: .primaryAction) {
                if sessions.count > 1 {
                    // With several servers ticked, + asks which one to add to.
                    Menu("Add Artist", systemImage: "plus") {
                        ForEach(sessions) { target in
                            Button(target.instance.name) { addTarget = target }
                        }
                    }
                } else {
                    Button("Add Artist", systemImage: "plus") { addTarget = sessions.first }
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Select", systemImage: "checkmark.circle") { withAnimation { model.selection.isSelecting = true } }
                    // Not while the first load runs, so it doesn't flicker when the rows arrive.
                    .disabled(!isFirstLoad && model.visible.isEmpty)
            }
            ToolbarItem(placement: .primaryAction) {
                Menu("Sort and Filter", systemImage: filter == .all ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill") {
                    Picker("Layout", selection: $layout) {
                        ForEach(LibraryLayout.allCases, id: \.self) { Label($0.title, systemImage: $0.systemImage).tag($0) }
                    }
                    Picker("Filter", selection: $filter) {
                        ForEach(ArtistFilterOption.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    Picker("Sort", selection: $sort) {
                        ForEach(ArtistSortOption.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                }
            }
            }
        }
        // Leaving the tab ends Select mode, so stale picks can't be deleted later. Sheets don't trigger this.
        .onDisappear { model.selection.end() }
        // Tapping the Library tab again also closes a screen opened after adding.
        .onChange(of: popToRoot) { if isLibrarySectionActive { justAdded = nil } }
        // Switching to another Library section ends Select mode and closes search here too, so
        // the keyboard doesn't keep typing into a hidden list. The search text is kept.
        .onChange(of: isLibrarySectionActive) { _, active in
            if !active {
                model.selection.end()
                searchPresented = false
            }
        }
        .sheet(item: $bulkSheet, onDismiss: { if pendingRoot != nil { askMove = true } }) { sheet in
            bulkSheetView(sheet)
        }
        .sensoryFeedback(.success, trigger: successTick)
        .onAppear {
            model.filter = filter
            model.sort = sort
        }
        .onChange(of: filter) { model.filter = filter }
        .onChange(of: sort) { model.sort = sort }
        .task {
            if case .idle = model.state { await model.load() }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch layout {
        case .list: artistList
        case .grid: artistGrid
        }
    }

    private var artistList: some View {
        List {
            if librarySwitch != nil {
                LibrarySwitchRow().listHeaderRow()
            }
            if !failures.isEmpty {
                ServerFailuresBanner(failures: failures).listHeaderRow()
            }
            ForEach(model.visible) { served in
                if model.selection.isSelecting {
                    SelectableRow(isSelected: model.selection.ids.contains(served.id), toggle: { model.selection.toggle(served.id) }) {
                        row(served)
                    }
                } else {
                    NavigationLink(value: ArtistRoute(server: served.server.id, id: served.item.id)) {
                        row(served)
                    }
                    .contextMenu { menu(for: served) } preview: { preview(for: served) }
                    .confirmation("Delete \(served.item.artistName)?", for: served, pending: $pendingDelete) { deleteActions($0) }
                }
            }
        }
        .listStyle(.plain)
    }

    private var artistGrid: some View {
        ScrollView {
            LibrarySwitchRow()
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            if !failures.isEmpty {
                ServerFailuresBanner(failures: failures)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }
            LazyVGrid(columns: posterGridColumns, spacing: 16) {
                ForEach(model.visible) { served in
                    if model.selection.isSelecting {
                        Button { model.selection.toggle(served.id) } label: {
                            card(served, isSelected: model.selection.ids.contains(served.id))
                        }
                        .buttonStyle(.plain)
                    } else {
                        NavigationLink(value: ArtistRoute(server: served.server.id, id: served.item.id)) {
                            card(served, isSelected: nil)
                        }
                        .buttonStyle(.plain)
                        .contextMenu { menu(for: served) } preview: { preview(for: served) }
                        .confirmation("Delete \(served.item.artistName)?", for: served, pending: $pendingDelete) { deleteActions($0) }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
    }

    @ViewBuilder
    private func detail(_ route: ArtistRoute) -> some View {
        if let target = session(for: route.server) {
            ArtistDetailScreen(
                artistID: route.id,
                session: target,
                onChange: { model.replace($0, on: route.server) },
                onDelete: { Task { await model.load() } }
            )
        }
    }

    private func row(_ served: Served<Artist>) -> some View {
        ArtistRow(artist: served.item, connection: session(for: served.server.id)?.connection, serverName: showsServer ? served.server.name : nil,
                  isDownloading: model.downloading[served.id] != nil)
    }

    private func card(_ served: Served<Artist>, isSelected: Bool?) -> some View {
        ArtistCard(artist: served.item, connection: session(for: served.server.id)?.connection, isSelected: isSelected,
                   serverName: showsServer ? served.server.name : nil, isDownloading: model.downloading[served.id] != nil)
    }

    @ViewBuilder
    private func bulkSheetView(_ sheet: ArtistBulkSheet) -> some View {
        switch sheet {
        case .profile:
            if let client = selectedSession?.client {
                BulkChoiceSheet(title: "Quality Profile", load: { () async throws(APIError) -> [QualityProfile] in try await client.qualityProfiles() }, label: \.name) {
                    applyEdit(ArtistBulkEdit(qualityProfileID: $0.id))
                }
            }
        case .metadataProfile:
            if let client = selectedSession?.client {
                BulkChoiceSheet(title: "Metadata Profile", load: { () async throws(APIError) -> [MetadataProfile] in try await client.metadataProfiles() }, label: \.name) {
                    applyEdit(ArtistBulkEdit(metadataProfileID: $0.id))
                }
            }
        case .rootFolder:
            if let client = selectedSession?.client {
                BulkChoiceSheet(title: "Root Folder", load: { () async throws(APIError) -> [String] in try await client.rootFolders().map(\.path) }, label: { $0 }) {
                    pendingRoot = $0
                }
            }
        case .newAlbums:
            BulkChoiceSheet(title: "Monitor New Albums", options: NewAlbumMonitoring.allCases, label: \.title) {
                applyEdit(ArtistBulkEdit(monitorNewItems: $0))
            }
        case .tags:
            if let client = selectedSession?.client {
                BulkTagsSheet(source: client) { tags, mode in applyEdit(ArtistBulkEdit(tags: tags, applyTags: mode)) }
            }
        case .delete:
            BulkDeleteSheet(titles: model.selectedArtists.map(\.item.artistName), noun: "artist", nounPlural: "artists") { files, exclude in
                model.lastActionError = nil
                guard let outcome = await model.bulkDelete(deleteFiles: files, addImportExclusion: exclude) else { return false }
                model.lastActionError = nil
                feedback.report(outcome, verb: "Deleted", singular: "artist", plural: "artists")
                return !outcome.isFailure
            }
        }
    }

    /// Applies one change to every selected artist and reports it in the banner.
    private func applyEdit(_ edit: ArtistBulkEdit) {
        Task {
            feedback.tap()
            model.lastActionError = nil
            guard let outcome = await model.bulkEdit(edit) else { return }
            model.lastActionError = nil
            feedback.report(outcome, verb: "Updated", singular: "artist", plural: "artists")
        }
    }

    @ViewBuilder
    private func deleteActions(_ served: Served<Artist>) -> some View {
        Button("Delete", role: .destructive) { Task { await run { await model.delete(served.id, deleteFiles: false) } } }
        Button("Delete and Remove Files", role: .destructive) { Task { await run { await model.delete(served.id, deleteFiles: true) } } }
    }

    /// The long-press menu, the same in the list and the grid.
    @ViewBuilder
    private func menu(for served: Served<Artist>) -> some View {
        let artist = served.item
        Button(artist.monitored ? "Unmonitor" : "Monitor", systemImage: artist.monitored ? "bookmark.slash" : "bookmark") {
            Task { await run { await model.toggleMonitored(served.id) } }
        }
        if let client = session(for: served.server.id)?.client {
            Button("Search Monitored Albums", systemImage: "magnifyingglass") {
                Task {
                    await feedback.search(
                        artist.artistName,
                        start: { () async throws(APIError) -> Int? in try await client.searchArtist(id: artist.id) },
                        status: { id async throws(APIError) in try await client.commandStatus(id: id) }
                    )
                }
            }
        }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = served }
    }

    private func preview(for served: Served<Artist>) -> some View {
        let artist = served.item
        return MediaPreview(
            title: artist.artistName,
            subtitle: [artist.artistType, artist.genres.first, showsServer ? served.server.name : nil].compactMap { $0 }.joined(separator: " · "),
            overview: artist.overview,
            poster: session(for: served.server.id).flatMap { LidarrCovers.artistPoster(artist, connection: $0.connection) }
        )
    }

    /// Runs an action and gives haptic feedback when it succeeded.
    private func run(_ action: () async -> Void) async {
        feedback.tap()
        model.lastActionError = nil
        await action()
        if let error = model.lastActionError {
            model.lastActionError = nil
            if error != .cancelled { feedback.fail(error) }
        } else {
            successTick += 1
        }
    }
}

/// An artist as a card in the grid: image, name and a progress bar tinted like the list's.
struct ArtistCard: View {
    let artist: Artist
    let connection: Connection?
    var isSelected: Bool?
    /// Shown when several servers are ticked.
    var serverName: String?
    /// Something of this artist is in the queue: the bar turns purple.
    var isDownloading = false

    var body: some View {
        PosterCard(
            poster: connection.flatMap { LidarrCovers.artistPoster(artist, connection: $0) },
            title: artist.artistName,
            monitored: artist.monitored,
            isSelected: isSelected
        ) {
            if let serverName {
                ServerNameLabel(name: serverName)
            }
            if let stats = artist.statistics, stats.trackCount > 0 {
                ArtistProgressBar(artist: artist, stats: stats, isDownloading: isDownloading)
            } else {
                // Keeps every card the same height.
                ProgressView(value: 0).hidden()
            }
        }
    }
}

struct ArtistRow: View {
    let artist: Artist
    let connection: Connection?
    /// Shown when several servers are ticked.
    var serverName: String?
    /// Something of this artist is in the queue: the bar turns purple.
    var isDownloading = false

    private var facts: String {
        var parts: [String] = []
        if let count = artist.statistics?.albumCount, count > 0 { parts.append(count == 1 ? "1 album" : "\(count) albums") }
        if let genre = artist.genres.first { parts.append(genre) }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 12) {
            PosterView(source: connection.flatMap { LidarrCovers.artistPoster(artist, connection: $0) }, width: 50)
            VStack(alignment: .leading, spacing: 4) {
                Text(artist.artistName)
                    .font(.headline)
                    .lineLimit(2)
                if !facts.isEmpty {
                    Text(facts)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if let serverName {
                    ServerNameLabel(name: serverName)
                }
                if let stats = artist.statistics, stats.trackCount > 0 {
                    HStack(spacing: 8) {
                        ArtistProgressBar(artist: artist, stats: stats, isDownloading: isDownloading)
                            .frame(maxWidth: 120)
                        Text("\(stats.trackFileCount)/\(stats.trackCount)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
            }
            Spacer(minLength: 0)
            Image(systemName: artist.monitored ? "bookmark.fill" : "bookmark.slash")
                .foregroundStyle(artist.monitored ? Color.orange : Color.secondary)
                .accessibilityLabel(artist.monitored ? "Monitored" : "Not monitored")
        }
        .padding(.vertical, 2)
    }
}

struct ArtistProgressBar: View {
    let artist: Artist
    let stats: ArtistStatistics
    var isDownloading = false

    var body: some View {
        ProgressView(value: Double(min(stats.trackFileCount, stats.trackCount)), total: Double(stats.trackCount))
            .tint(isDownloading ? ActivityStatus.downloading.color : ArtistProgressKind(files: stats.trackFileCount, total: stats.trackCount, status: artist.status, monitored: artist.monitored).color)
            .accessibilityLabel("\(stats.trackFileCount) of \(stats.trackCount) tracks")
    }
}

extension ArtistProgressKind {
    /// The same colours as Sonarr's progress bars.
    var color: Color {
        switch self {
        case .completeEnded: .green
        case .completeContinuing: .blue
        case .missing: .red
        case .unmonitored: .orange
        }
    }
}

enum ArtistBulkSheet: String, Identifiable {
    case profile, metadataProfile, rootFolder, newAlbums, tags, delete
    var id: String { rawValue }
}
