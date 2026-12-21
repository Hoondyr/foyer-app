import Core
import LibraryManagerCore
import LibraryManagerUI
import RadarrCore
import SharedUI
import SwiftUI

struct MovieListScreen: View {
    let sessions: [RadarrSession]
    /// Ticked servers that couldn't be connected to.
    let connectFailures: [ServerFailure]

    @State private var model: MovieLibraryModel
    @AppStorage("radarr.filter") private var filter: MovieFilterOption = .all
    @AppStorage("radarr.sort") private var sort: MovieSortOption = .title
    // One setting for every Library section.
    @AppStorage("library.layout") private var layout: LibraryLayout = .list
    @State private var pendingDelete: Served<Movie>?
    @State private var successTick = 0
    @Environment(FeedbackCenter.self) private var feedback
    @Environment(AppEnvironment.self) private var environment
    @State private var addTarget: RadarrSession?
    @State private var justAdded: MovieRoute?
    @State private var bulkSheet: MovieBulkSheet?
    @State private var pendingRoot: String?
    @State private var askMove = false
    @Environment(\.librarySwitch) private var librarySwitch
    @Environment(\.isLibrarySectionActive) private var isLibrarySectionActive
    @Environment(\.libraryPopToRoot) private var popToRoot
    @Environment(\.libraryPush) private var push
    /// Asks the root to try the servers that couldn't be reached again.
    @Environment(\.retryServerConnections) private var retryConnections
    @State private var searchPresented = false

    init(sessions: [RadarrSession], connectFailures: [ServerFailure] = []) {
        self.sessions = sessions
        self.connectFailures = connectFailures
        _model = State(initialValue: MovieLibraryModel(servers: sessions.map { ServerClient<any RadarrServicing>(tag: $0.tag, client: $0.client) }))
    }

    private func session(for server: UUID) -> RadarrSession? {
        sessions.first { $0.id == server }
    }

    /// Server names show on rows and cards only when several servers are ticked.
    private var showsServer: Bool { sessions.count > 1 }

    private var failures: [ServerFailure] { connectFailures + model.failures }

    /// The one server the picks are on, for profile, folder and tags. nil with several.
    private var selectedSession: RadarrSession? {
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
                // The first load shows the list itself (just the switch row) with a spinner, so
                // the switch, Select and search don't move or flicker when the rows arrive.
                Group {
                    switch layout {
                    case .list: movieList
                    case .grid: movieGrid
                    }
                }
                .overlay { ProgressView() }
            } else {
            LoadableView(model.state, isEmpty: { $0.isEmpty }, emptyTitle: "No Movies", emptySystemImage: "film", retry: { await model.load() }) { _ in
                Group {
                    switch layout {
                    case .list: movieList
                    case .grid: movieGrid
                    }
                }
                .overlay {
                    if model.visible.isEmpty, !model.query.isEmpty {
                        ContentUnavailableView.search(text: model.query)
                    } else if model.visible.isEmpty, filter != .all {
                        ContentUnavailableView {
                            Label(FilterEmptyText.title, systemImage: "line.3.horizontal.decrease.circle")
                        } description: {
                            Text(FilterEmptyText.description(items: "movies", filter: filter.title))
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
        // Always shown, so Series and Movies line up and the switch sits in the same place.
        .searchable(text: $model.query, isPresented: $searchPresented, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search Movies")
        .refreshable {
            if !connectFailures.isEmpty { retryConnections() }
            await model.load()
        }
        .navigationTitle("Movies")
        .navigationSubtitle(model.selection.isSelecting ? "\(model.selection.ids.count) selected" : "")
        // The slim Edit / Delete bar takes the tab bar's place while selecting, as in Photos.
        .toolbar(model.selection.isSelecting ? .hidden : .automatic, for: .tabBar)
        // The Lists menu uses buttons that push onto the path: a NavigationLink inside a toolbar
        // menu doesn't always push, and navigationDestination(item:) kept rebuilding Missing.
        .navigationDestination(for: ExtraListRoute.self) { route in
            extraLists.first { $0.id == route.id }?.content
                .popsOnLibraryReselect()
        }
        .navigationDestination(for: MissingRoute.self) { _ in
            MissingMoviesScreen(sessions: sessions, connectFailures: connectFailures, onChange: { model.replace($0, on: $1) }, onDelete: { Task { await model.load() } })
                .popsOnLibraryReselect()
        }
        .navigationDestination(for: MovieRoute.self) { route in
            detail(route)
        }
        .navigationDestination(item: $justAdded) { route in
            detail(route)
        }
        .sheet(item: $addTarget) { target in
            AddMovieScreen(session: target) { movie in
                Task {
                    await model.load()
                    justAdded = MovieRoute(server: target.id, id: movie.id)
                }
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
                        Button("Monitor", systemImage: "bookmark") { applyEdit(MovieBulkEdit(monitored: true)) }
                        Button("Unmonitor", systemImage: "bookmark.slash") { applyEdit(MovieBulkEdit(monitored: false)) }
                        BulkServerSection(isOneServer: selectedSession != nil) {
                            Button("Quality Profile", systemImage: "slider.horizontal.3") { bulkSheet = .profile }
                            Button("Root Folder", systemImage: "folder") { bulkSheet = .rootFolder }
                            Button("Tags", systemImage: "tag") { bulkSheet = .tags }
                        }
                        Button("Minimum Availability", systemImage: "calendar") { bulkSheet = .availability }
                    }
                    // Hung on the Edit menu, so the question points at it rather than the top of the screen.
                    .confirmationDialog("Move files to the new folder?", isPresented: $askMove, titleVisibility: .visible) {
                        Button("Move") { if let root = pendingRoot { applyEdit(MovieBulkEdit(rootFolderPath: root, moveFiles: true)) }; pendingRoot = nil }
                        Button("Don't Move") { if let root = pendingRoot { applyEdit(MovieBulkEdit(rootFolderPath: root, moveFiles: false)) }; pendingRoot = nil }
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
                let lists = extraLists
                if lists.isEmpty {
                    NavigationLink(value: MissingRoute()) {
                        Label("Missing", systemImage: "exclamationmark.magnifyingglass")
                    }
                } else {
                    // Missing plus lists from add-ons (Bazarr's Missing Subtitles).
                    Menu("Lists", systemImage: "exclamationmark.magnifyingglass") {
                        Button("Missing", systemImage: "exclamationmark.magnifyingglass") { push(MissingRoute()) }
                        ForEach(lists) { list in
                            Button(list.title, systemImage: list.systemImage) { push(ExtraListRoute(id: list.id)) }
                        }
                    }
                }
            }
            ToolbarItem(placement: .primaryAction) {
                if sessions.count > 1 {
                    // With several servers ticked, + asks which one to add to.
                    Menu("Add Movie", systemImage: "plus") {
                        ForEach(sessions) { target in
                            Button(target.instance.name) { addTarget = target }
                        }
                    }
                } else {
                    Button("Add Movie", systemImage: "plus") { addTarget = sessions.first }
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
                        ForEach(MovieFilterOption.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    Picker("Sort", selection: $sort) {
                        ForEach(MovieSortOption.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                }
            }
            }
        }
        // Leaving the tab ends Select mode, so stale picks can't be deleted later. Sheets don't trigger this.
        .onDisappear { model.selection.end() }
        // Tapping the Library tab again also closes a screen opened after adding.
        .onChange(of: popToRoot) { if isLibrarySectionActive { justAdded = nil } }
        // Switching to another Library section ends Select mode and closes search here too,
        // so the keyboard doesn't keep typing into a hidden list. The search text is kept.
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

    private var movieList: some View {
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
                    NavigationLink(value: MovieRoute(server: served.server.id, id: served.item.id)) {
                        row(served)
                    }
                    .contextMenu { menu(for: served) } preview: { preview(for: served) }
                    .confirmation("Delete \(served.item.title)?", for: served, pending: $pendingDelete) { deleteActions($0) }
                }
            }
        }
        .listStyle(.plain)
    }

    private var movieGrid: some View {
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
                        NavigationLink(value: MovieRoute(server: served.server.id, id: served.item.id)) {
                            card(served, isSelected: nil)
                        }
                        .buttonStyle(.plain)
                        .contextMenu { menu(for: served) } preview: { preview(for: served) }
                        .confirmation("Delete \(served.item.title)?", for: served, pending: $pendingDelete) { deleteActions($0) }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
    }

    /// Lists that add-on servers linked to the ticked servers offer next to Missing, named
    /// after their server when there are several.
    private var extraLists: [ExtraList] {
        let found = sessions.flatMap { session in
            environment.addOns(for: session.instance).flatMap { addOn in
                addOn.module.extraLists(instance: addOn.instance, hostKind: "radarr", context: environment.context) { ref in
                    guard case let .movie(id) = ref else { return AnyView(EmptyView()) }
                    return AnyView(detail(MovieRoute(server: session.id, id: id)))
                }
                .map { (list: $0, server: addOn.instance.name) }
            }
        }
        let several = Set(found.map { $0.server }).count > 1
        var seen = Set<String>()
        return found.compactMap { entry in
            guard seen.insert(entry.list.id).inserted else { return nil }
            let title = several ? "\(entry.list.title) · \(entry.server)" : entry.list.title
            return ExtraList(id: entry.list.id, title: title, systemImage: entry.list.systemImage, content: entry.list.content)
        }
    }

    @ViewBuilder
    private func detail(_ route: MovieRoute) -> some View {
        if let target = session(for: route.server) {
            MovieDetailScreen(movieID: route.id, session: target, onChange: { model.replace($0, on: route.server) }, onDelete: { Task { await model.load() } })
        }
    }

    private func row(_ served: Served<Movie>) -> some View {
        MovieRow(movie: served.item, connection: session(for: served.server.id)?.connection, serverName: showsServer ? served.server.name : nil,
                 isDownloading: model.downloading[served.id] != nil)
    }

    private func card(_ served: Served<Movie>, isSelected: Bool?) -> some View {
        MovieCard(movie: served.item, connection: session(for: served.server.id)?.connection, isSelected: isSelected, serverName: showsServer ? served.server.name : nil,
                  isDownloading: model.downloading[served.id] != nil)
    }

    @ViewBuilder
    private func deleteActions(_ served: Served<Movie>) -> some View {
        Button("Delete", role: .destructive) { Task { await run { await model.delete(served.id, deleteFiles: false) } } }
        Button("Delete and Remove Files", role: .destructive) { Task { await run { await model.delete(served.id, deleteFiles: true) } } }
    }

    /// The long-press menu, the same in the list and the grid.
    @ViewBuilder
    private func menu(for served: Served<Movie>) -> some View {
        let movie = served.item
        Button(movie.monitored ? "Unmonitor" : "Monitor", systemImage: movie.monitored ? "bookmark.slash" : "bookmark") {
            Task { await run { await model.toggleMonitored(served.id) } }
        }
        if let client = session(for: served.server.id)?.client {
            Button("Search", systemImage: "magnifyingglass") {
                startSearch(movie.title, client: client) { () async throws(APIError) -> Int? in try await client.searchMovie(id: movie.id) }
            }
        }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = served }
    }

    private func preview(for served: Served<Movie>) -> some View {
        let movie = served.item
        return MediaPreview(
            title: movie.title,
            subtitle: [movie.year.map(String.init), movie.studio, showsServer ? served.server.name : nil].compactMap { $0 }.joined(separator: " · "),
            overview: movie.overview,
            poster: session(for: served.server.id).flatMap { CoverImages.smallPoster(movie.images, connection: $0.connection) }
        )
    }

    @ViewBuilder
    private func bulkSheetView(_ sheet: MovieBulkSheet) -> some View {
        switch sheet {
        case .profile:
            if let client = selectedSession?.client {
                BulkChoiceSheet(title: "Quality Profile", load: { () async throws(APIError) -> [QualityProfile] in try await client.qualityProfiles() }, label: \.name) {
                    applyEdit(MovieBulkEdit(qualityProfileID: $0.id))
                }
            }
        case .rootFolder:
            if let client = selectedSession?.client {
                BulkChoiceSheet(title: "Root Folder", load: { () async throws(APIError) -> [String] in try await client.rootFolders().map(\.path) }, label: { $0 }) {
                    pendingRoot = $0
                }
            }
        case .availability:
            BulkChoiceSheet(title: "Minimum Availability", options: MinimumAvailability.allCases, label: \.label) {
                applyEdit(MovieBulkEdit(minimumAvailability: $0))
            }
        case .tags:
            if let client = selectedSession?.client {
                BulkTagsSheet(source: client) { tags, mode in applyEdit(MovieBulkEdit(tags: tags, applyTags: mode)) }
            }
        case .delete:
            BulkDeleteSheet(titles: model.selectedMovies.map(\.item.title), noun: "movie", nounPlural: "movies") { files, exclude in
                model.lastActionError = nil
                guard let outcome = await model.bulkDelete(deleteFiles: files, addImportExclusion: exclude) else { return false }
                model.lastActionError = nil
                feedback.report(outcome, verb: "Deleted", singular: "movie", plural: "movies")
                return !outcome.isFailure
            }
        }
    }

    /// Applies one change to every selected movie and reports it in the banner.
    private func applyEdit(_ edit: MovieBulkEdit) {
        Task {
            feedback.tap()
            model.lastActionError = nil
            guard let outcome = await model.bulkEdit(edit) else { return }
            model.lastActionError = nil
            feedback.report(outcome, verb: "Updated", singular: "movie", plural: "movies")
        }
    }

    /// Starts a server search and follows it in the feedback banner.
    private func startSearch(_ label: String, client: RadarrClient, _ start: @escaping () async throws(APIError) -> Int?) {
        Task {
            await feedback.search(label, start: start, status: { id async throws(APIError) in try await client.commandStatus(id: id) })
        }
    }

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

struct MovieRow: View {
    let movie: Movie
    let connection: Connection?
    /// Shown when several servers are ticked.
    var serverName: String?
    /// The movie is in the queue: its status reads Downloading in purple, as in Radarr.
    var isDownloading = false

    var body: some View {
        HStack(spacing: 12) {
            PosterView(source: connection.flatMap { CoverImages.smallPoster(movie.images, connection: $0) }, width: 50)
            VStack(alignment: .leading, spacing: 4) {
                Text(movie.title).font(.headline).lineLimit(2)
                Text([movie.year.map(String.init), movie.runtime.flatMap { $0 > 0 ? "\($0) min" : nil }].compactMap { $0 }.joined(separator: " · "))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                MovieFileStatus(movie: movie, isDownloading: isDownloading)
                    .font(.caption)
                if let serverName {
                    ServerNameLabel(name: serverName)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: movie.monitored ? "bookmark.fill" : "bookmark.slash")
                .foregroundStyle(movie.monitored ? Color.orange : Color.secondary)
                .accessibilityLabel(movie.monitored ? "Monitored" : "Not monitored")
        }
        .padding(.vertical, 2)
    }
}

/// "1080p · 8.4 GB", "Missing", "Not downloaded" or "Not released".
struct MovieFileStatus: View {
    let movie: Movie
    var isDownloading = false

    var body: some View {
        let state = MovieFileState(movie)
        if isDownloading {
            Text(ActivityStatus.downloading.label).foregroundStyle(ActivityStatus.downloading.color)
        } else {
            fileStatus(state)
        }
    }

    @ViewBuilder
    private func fileStatus(_ state: MovieFileState) -> some View {
        switch state {
        case .downloaded:
            let size = movie.movieFile?.size ?? movie.sizeOnDisk ?? 0
            Text([movie.movieFile?.qualityName, size > 0 ? size.formatted(.byteCount(style: .file)) : nil].compactMap { $0 }.joined(separator: " · "))
                .foregroundStyle(state.color)
        case .missing, .notDownloaded, .notReleased:
            Text(state.cardText).foregroundStyle(state.color)
        }
    }
}

/// A movie as a card in the grid: poster, title and one coloured status word.
struct MovieCard: View {
    let movie: Movie
    let connection: Connection?
    let isSelected: Bool?
    /// Shown when several servers are ticked.
    var serverName: String?
    /// The movie is in the queue: its status reads Downloading in purple, as in Radarr.
    var isDownloading = false

    var body: some View {
        let state = MovieFileState(movie)
        PosterCard(
            poster: connection.flatMap { CoverImages.smallPoster(movie.images, connection: $0) },
            title: movie.title,
            monitored: movie.monitored,
            isSelected: isSelected
        ) {
            if let serverName {
                ServerNameLabel(name: serverName)
            }
            if isDownloading {
                Text(ActivityStatus.downloading.label).foregroundStyle(ActivityStatus.downloading.color)
            } else {
                Text(state.cardText).foregroundStyle(state.color)
            }
        }
    }
}

extension MovieFileState {
    /// The same colours as the list: green on disk, red missing, grey otherwise.
    var color: Color {
        switch self {
        case .downloaded: .green
        case .missing: .red
        case .notDownloaded, .notReleased: .secondary
        }
    }
}

/// The sheets the mass editor opens.
enum MovieBulkSheet: String, Identifiable {
    case profile, rootFolder, availability, tags, delete
    var id: String { rawValue }
}

/// A pick in the Lists menu: Missing, or an add-on's list by id.
/// A list an add-on offers next to Missing (Bazarr's Missing Subtitles), by its id.
private struct ExtraListRoute: Hashable {
    let id: String
}
