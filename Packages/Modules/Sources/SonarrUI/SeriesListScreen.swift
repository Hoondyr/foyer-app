import Core
import LibraryManagerCore
import LibraryManagerUI
import SharedUI
import SonarrCore
import SwiftUI

struct SeriesListScreen: View {
    let sessions: [SonarrSession]
    /// Ticked servers that couldn't be connected to.
    let connectFailures: [ServerFailure]

    @State private var model: SeriesLibraryModel
    @AppStorage("sonarr.filter") private var filter: SeriesFilterOption = .all
    @AppStorage("sonarr.sort") private var sort: SeriesSortOption = .title
    // One setting for every Library section.
    @AppStorage("library.layout") private var layout: LibraryLayout = .list
    @State private var pendingDelete: Served<Series>?
    @State private var successTick = 0
    @Environment(FeedbackCenter.self) private var feedback
    @Environment(AppEnvironment.self) private var environment
    @State private var addTarget: SonarrSession?
    @State private var justAdded: SeriesRoute?
    @State private var bulkSheet: SeriesBulkSheet?
    @State private var pendingRoot: String?
    @State private var askMove = false
    @Environment(\.librarySwitch) private var librarySwitch
    @Environment(\.isLibrarySectionActive) private var isLibrarySectionActive
    @Environment(\.libraryPopToRoot) private var popToRoot
    @Environment(\.libraryPush) private var push
    /// Asks the root to try the servers that couldn't be reached again.
    @Environment(\.retryServerConnections) private var retryConnections
    @State private var searchPresented = false

    init(sessions: [SonarrSession], connectFailures: [ServerFailure] = []) {
        self.sessions = sessions
        self.connectFailures = connectFailures
        _model = State(initialValue: SeriesLibraryModel(servers: sessions.map { ServerClient<any SonarrServicing>(tag: $0.tag, client: $0.client) }))
    }

    private func session(for server: UUID) -> SonarrSession? {
        sessions.first { $0.id == server }
    }

    /// Server names show on rows and cards only when several servers are ticked.
    private var showsServer: Bool { sessions.count > 1 }

    private var failures: [ServerFailure] { connectFailures + model.failures }

    /// The one server the picks are on, for profile, folder and tags. nil with several.
    private var selectedSession: SonarrSession? {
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
                    case .list: seriesList
                    case .grid: seriesGrid
                    }
                }
                .overlay { ProgressView() }
            } else {
            LoadableView(model.state, isEmpty: { $0.isEmpty }, emptyTitle: "No Series", emptySystemImage: "tv", retry: { await model.load() }) { _ in
                Group {
                    switch layout {
                    case .list: seriesList
                    case .grid: seriesGrid
                    }
                }
                .overlay {
                    if model.visible.isEmpty, !model.query.isEmpty {
                        ContentUnavailableView.search(text: model.query)
                    } else if model.visible.isEmpty, filter != .all {
                        ContentUnavailableView {
                            Label(FilterEmptyText.title, systemImage: "line.3.horizontal.decrease.circle")
                        } description: {
                            Text(FilterEmptyText.description(items: "series", filter: filter.title))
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
        .searchable(text: $model.query, isPresented: $searchPresented, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search Series")
        .refreshable {
            if !connectFailures.isEmpty { retryConnections() }
            await model.load()
        }
        .navigationTitle("Series")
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
            MissingEpisodesScreen(sessions: sessions, connectFailures: connectFailures, onChange: { model.replace($0, on: $1) }, onDelete: { Task { await model.load() } })
                .popsOnLibraryReselect()
        }
        .navigationDestination(for: SeriesRoute.self) { route in
            detail(route)
        }
        .navigationDestination(item: $justAdded) { route in
            detail(route)
        }
        .sheet(item: $addTarget) { target in
            AddSeriesScreen(session: target) { series in
                Task {
                    await model.load()
                    justAdded = SeriesRoute(server: target.id, id: series.id)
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
                        Button("Monitor", systemImage: "bookmark") { applyEdit(SeriesBulkEdit(monitored: true)) }
                        Button("Unmonitor", systemImage: "bookmark.slash") { applyEdit(SeriesBulkEdit(monitored: false)) }
                        BulkServerSection(isOneServer: selectedSession != nil) {
                            Button("Quality Profile", systemImage: "slider.horizontal.3") { bulkSheet = .profile }
                            Button("Root Folder", systemImage: "folder") { bulkSheet = .rootFolder }
                            Button("Tags", systemImage: "tag") { bulkSheet = .tags }
                        }
                        Button("Series Type", systemImage: "list.number") { bulkSheet = .seriesType }
                        Menu("Season Folders", systemImage: "folder.badge.gearshape") {
                            Button("On") { applyEdit(SeriesBulkEdit(seasonFolder: true)) }
                            Button("Off") { applyEdit(SeriesBulkEdit(seasonFolder: false)) }
                        }
                    }
                    // Hung on the Edit menu, so the question points at it rather than the top of the screen.
                    .confirmationDialog("Move files to the new folder?", isPresented: $askMove, titleVisibility: .visible) {
                        Button("Move") { if let root = pendingRoot { applyEdit(SeriesBulkEdit(rootFolderPath: root, moveFiles: true)) }; pendingRoot = nil }
                        Button("Don't Move") { if let root = pendingRoot { applyEdit(SeriesBulkEdit(rootFolderPath: root, moveFiles: false)) }; pendingRoot = nil }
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
                    Menu("Add Series", systemImage: "plus") {
                        ForEach(sessions) { target in
                            Button(target.instance.name) { addTarget = target }
                        }
                    }
                } else {
                    Button("Add Series", systemImage: "plus") { addTarget = sessions.first }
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
                        ForEach(SeriesFilterOption.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    Picker("Sort", selection: $sort) {
                        ForEach(SeriesSortOption.allCases, id: \.self) { Text($0.title).tag($0) }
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

    private var seriesList: some View {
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
                    NavigationLink(value: SeriesRoute(server: served.server.id, id: served.item.id)) {
                        row(served)
                    }
                    .contextMenu { menu(for: served) } preview: { preview(for: served) }
                    .confirmation("Delete \(served.item.title)?", for: served, pending: $pendingDelete) { deleteActions($0) }
                }
            }
        }
        .listStyle(.plain)
    }

    private var seriesGrid: some View {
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
                        NavigationLink(value: SeriesRoute(server: served.server.id, id: served.item.id)) {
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
                addOn.module.extraLists(instance: addOn.instance, hostKind: "sonarr", context: environment.context) { ref in
                    guard case let .series(id) = ref else { return AnyView(EmptyView()) }
                    return AnyView(detail(SeriesRoute(server: session.id, id: id)))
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
    private func detail(_ route: SeriesRoute) -> some View {
        if let target = session(for: route.server) {
            SeriesDetailScreen(
                seriesID: route.id,
                session: target,
                onChange: { model.replace($0, on: route.server) },
                onDelete: { Task { await model.load() } }
            )
        }
    }

    private func row(_ served: Served<Series>) -> some View {
        SeriesRow(series: served.item, connection: session(for: served.server.id)?.connection, serverName: showsServer ? served.server.name : nil,
                  downloads: model.downloading[served.id])
    }

    private func card(_ served: Served<Series>, isSelected: Bool?) -> some View {
        SeriesCard(series: served.item, connection: session(for: served.server.id)?.connection, isSelected: isSelected, serverName: showsServer ? served.server.name : nil,
                   downloads: model.downloading[served.id])
    }

    @ViewBuilder
    private func deleteActions(_ served: Served<Series>) -> some View {
        Button("Delete", role: .destructive) { Task { await run { await model.delete(served.id, deleteFiles: false) } } }
        Button("Delete and Remove Files", role: .destructive) { Task { await run { await model.delete(served.id, deleteFiles: true) } } }
    }

    /// The long-press menu, the same in the list and the grid.
    @ViewBuilder
    private func menu(for served: Served<Series>) -> some View {
        let series = served.item
        Button(series.monitored ? "Unmonitor" : "Monitor", systemImage: series.monitored ? "bookmark.slash" : "bookmark") {
            Task { await run { await model.toggleMonitored(served.id) } }
        }
        if let client = session(for: served.server.id)?.client {
            Button("Search Monitored Episodes", systemImage: "magnifyingglass") {
                startSearch(series.title, client: client) { () async throws(APIError) -> Int? in try await client.searchSeries(id: series.id) }
            }
        }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = served }
    }

    private func preview(for served: Served<Series>) -> some View {
        let series = served.item
        return MediaPreview(
            title: series.title,
            subtitle: [series.year.map(String.init), series.network, showsServer ? served.server.name : nil].compactMap { $0 }.joined(separator: " · "),
            overview: series.overview,
            poster: session(for: served.server.id).flatMap { CoverImages.smallPoster(series.images, connection: $0.connection) }
        )
    }

    @ViewBuilder
    private func bulkSheetView(_ sheet: SeriesBulkSheet) -> some View {
        switch sheet {
        case .profile:
            if let client = selectedSession?.client {
                BulkChoiceSheet(title: "Quality Profile", load: { () async throws(APIError) -> [QualityProfile] in try await client.qualityProfiles() }, label: \.name) {
                    applyEdit(SeriesBulkEdit(qualityProfileID: $0.id))
                }
            }
        case .rootFolder:
            if let client = selectedSession?.client {
                BulkChoiceSheet(title: "Root Folder", load: { () async throws(APIError) -> [String] in try await client.rootFolders().map(\.path) }, label: { $0 }) {
                    pendingRoot = $0
                }
            }
        case .seriesType:
            BulkChoiceSheet(title: "Series Type", options: SeriesType.allCases, label: \.title) { applyEdit(SeriesBulkEdit(seriesType: $0)) }
        case .tags:
            if let client = selectedSession?.client {
                BulkTagsSheet(source: client) { tags, mode in applyEdit(SeriesBulkEdit(tags: tags, applyTags: mode)) }
            }
        case .delete:
            BulkDeleteSheet(titles: model.selectedSeries.map(\.item.title), noun: "series", nounPlural: "series") { files, exclude in
                model.lastActionError = nil
                guard let outcome = await model.bulkDelete(deleteFiles: files, addImportListExclusion: exclude) else { return false }
                model.lastActionError = nil
                feedback.report(outcome, verb: "Deleted", singular: "series", plural: "series")
                return !outcome.isFailure
            }
        }
    }

    /// Applies one change to every selected series and reports it in the banner.
    private func applyEdit(_ edit: SeriesBulkEdit) {
        Task {
            feedback.tap()
            model.lastActionError = nil
            guard let outcome = await model.bulkEdit(edit) else { return }
            model.lastActionError = nil
            feedback.report(outcome, verb: "Updated", singular: "series", plural: "series")
        }
    }

    /// Starts a server search and follows it in the feedback banner.
    private func startSearch(_ label: String, client: SonarrClient, _ start: @escaping () async throws(APIError) -> Int?) {
        Task {
            await feedback.search(label, start: start, status: { id async throws(APIError) in try await client.commandStatus(id: id) })
        }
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

/// A series as a card in the grid: poster, title and a progress bar tinted like the list's.
struct SeriesCard: View {
    let series: Series
    let connection: Connection?
    let isSelected: Bool?
    /// Shown when several servers are ticked.
    var serverName: String?
    /// New episodes of this series in the queue, if any of it is: the bar turns purple and fills
    /// with them too, so a show with no files yet still shows its downloads.
    var downloads: Int?

    var body: some View {
        PosterCard(
            poster: connection.flatMap { CoverImages.smallPoster(series.images, connection: $0) },
            title: series.title,
            monitored: series.monitored,
            isSelected: isSelected
        ) {
            if let serverName {
                ServerNameLabel(name: serverName)
            }
            if let stats = series.statistics, stats.episodeCount > 0 {
                ProgressView(value: Double(min(stats.episodeFileCount + (downloads ?? 0), stats.episodeCount)), total: Double(stats.episodeCount))
                    .tint(downloads != nil ? ActivityStatus.downloading.color : SeriesProgressKind(files: stats.episodeFileCount, total: stats.episodeCount, status: series.status, monitored: series.monitored).color)
                    .accessibilityLabel("\(stats.episodeFileCount) of \(stats.episodeCount) episodes")
            } else {
                // Keeps every card the same height.
                ProgressView(value: 0).hidden()
            }
        }
    }
}

struct SeriesRow: View {
    let series: Series
    let connection: Connection?
    /// Shown when several servers are ticked.
    var serverName: String?
    /// New episodes of this series in the queue, if any of it is: the bar turns purple and fills
    /// with them too, so a show with no files yet still shows its downloads.
    var downloads: Int?

    private var progress: (files: Int, total: Int)? {
        guard let stats = series.statistics, stats.episodeCount > 0 else { return nil }
        return (stats.episodeFileCount, stats.episodeCount)
    }

    var body: some View {
        HStack(spacing: 12) {
            PosterView(source: connection.flatMap { CoverImages.smallPoster(series.images, connection: $0) }, width: 50)
            VStack(alignment: .leading, spacing: 4) {
                Text(series.title)
                    .font(.headline)
                    .lineLimit(2)
                Text([series.year.map(String.init), series.network].compactMap { $0 }.joined(separator: " · "))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let serverName {
                    ServerNameLabel(name: serverName)
                }
                if let progress {
                    HStack(spacing: 8) {
                        ProgressView(value: Double(min(progress.files + (downloads ?? 0), progress.total)), total: Double(progress.total))
                            .tint(downloads != nil ? ActivityStatus.downloading.color : SeriesProgressKind(files: progress.files, total: progress.total, status: series.status, monitored: series.monitored).color)
                            .frame(maxWidth: 120)
                        // Like Sonarr's "1/12 (+2 downloading)", shortened.
                        Text("\(progress.files)/\(progress.total)" + (downloads.map { $0 > 0 ? " +\($0)" : "" } ?? ""))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
            }
            Spacer(minLength: 0)
            Image(systemName: series.monitored ? "bookmark.fill" : "bookmark.slash")
                .foregroundStyle(series.monitored ? Color.orange : Color.secondary)
                .accessibilityLabel(series.monitored ? "Monitored" : "Not monitored")
        }
        .padding(.vertical, 2)
    }
}

extension SeriesProgressKind {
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

/// The sheets the mass editor opens.
enum SeriesBulkSheet: String, Identifiable {
    case profile, rootFolder, seriesType, tags, delete
    var id: String { rawValue }
}

/// A pick in the Lists menu: Missing, or an add-on's list by id.
/// A list an add-on offers next to Missing (Bazarr's Missing Subtitles), by its id.
private struct ExtraListRoute: Hashable {
    let id: String
}
