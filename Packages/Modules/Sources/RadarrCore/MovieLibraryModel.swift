import Core
import Foundation
import LibraryManagerCore
import Observation

@MainActor
@Observable
public final class MovieLibraryModel {
    public private(set) var state: Loadable<[Served<Movie>]> = .idle
    /// Ticked servers that didn't answer on the last load, while others did.
    public private(set) var failures: [ServerFailure] = []
    /// Items with anything in the download queue, shown in purple like the web UI, with how many new
    /// pieces each is getting (Sonarr: episodes without a file yet; 0 elsewhere). Read on each load.
    public private(set) var downloading: [ServedID: Int] = [:]
    public var query = ""
    public var filter: MovieFilterOption = .all
    public var sort: MovieSortOption = .title
    public var lastActionError: APIError?
    /// Select mode for the mass editor.
    public var selection = ItemSelection<ServedID>()
    /// True while a mass edit or delete is being sent and the list reloads.
    public private(set) var isBulkRunning = false

    @ObservationIgnored public let servers: [ServerClient<any RadarrServicing>]
    @ObservationIgnored private let writes = SerialQueue()

    public init(servers: [ServerClient<any RadarrServicing>]) {
        self.servers = servers
    }

    public var visible: [Served<Movie>] {
        MovieFilter.apply(state.value ?? [], query: query, filter: filter, sort: sort)
    }

    public func client(for server: UUID) -> (any RadarrServicing)? {
        servers.first { $0.tag.id == server }?.client
    }

    public func load() async {
        let previous = state.value
        state = .loading(previous: previous)
        do throws(APIError) {
            let result = try await MultiServerLoad.all(servers) { (client: any RadarrServicing) async throws(APIError) -> [Movie] in
                try await client.movies()
            }
            if result.items.isEmpty, let first = result.failures.first, result.failures.count == servers.count {
                failures = []
                state = .failed(first.error, previous: previous)
                return
            }
            failures = result.failures
            state = .loaded(result.items)
            // Picks on a server that didn't answer stay: their items weren't reloaded, not deleted.
            let unanswered = Set(result.failures.map(\.server.id))
            selection.prune(to: Set(result.items.map(\.id)).union(selection.ids.filter { unanswered.contains($0.server) }))
            downloading = await queuedItems(on: servers, queue: { (client: any RadarrServicing) async throws(APIError) -> [RadarrQueueRecord] in try await client.queue() }, item: { $0.movieId ?? $0.movie?.id })
        } catch {
            state = error == .cancelled || Task.isCancelled ? .restoring(previous) : .failed(error, previous: previous)
        }
    }

    public func toggleMonitored(_ id: ServedID) async {
        await writes.run { await self.performToggleMonitored(id) }
    }

    private func performToggleMonitored(_ id: ServedID) async {
        guard let current = state.value?.first(where: { $0.id == id }), let client = client(for: id.server) else { return }
        let target = !current.item.monitored
        update(id) { $0.monitored = target }
        do {
            try await client.setMovieMonitored(id: id.item, target)
        } catch {
            update(id) { $0.monitored = current.item.monitored }
            lastActionError = error
        }
    }

    public func search(_ id: ServedID) async {
        do {
            try await client(for: id.server)?.searchMovie(id: id.item)
        } catch {
            lastActionError = error
        }
    }

    public func delete(_ id: ServedID, deleteFiles: Bool) async {
        do {
            try await client(for: id.server)?.deleteMovie(id: id.item, deleteFiles: deleteFiles)
            if let list = state.value { state = .loaded(list.filter { $0.id != id }) }
        } catch {
            lastActionError = error
        }
    }

    /// Selects every movie the search and filter show; earlier picks that are hidden stay selected.
    public func selectAllVisible() {
        selection.ids.formUnion(visible.map(\.id))
    }

    /// The selected movies: the shown ones in list order, then any hidden by search or filter.
    public var selectedMovies: [Served<Movie>] {
        let shown = visible.filter { selection.ids.contains($0.id) }
        let shownIDs = Set(shown.map(\.id))
        let hidden = (state.value ?? []).filter { selection.ids.contains($0.id) && !shownIDs.contains($0.id) }
        return shown + hidden
    }

    /// The servers the selection is on. Profile, folder and tags need exactly one.
    public var selectedServers: Set<UUID> { Set(selection.ids.map(\.server)) }

    /// Applies one change to every selected movie, one request per server. Select mode ends
    /// when every server succeeded; either way the list reloads.
    public func bulkEdit(_ edit: MovieBulkEdit) async -> BulkOutcome? {
        await bulk { (client: any RadarrServicing, ids: [Int]) async throws(APIError) in try await client.editMovies(ids: ids, edit) }
    }

    /// Removes every selected movie from the library.
    public func bulkDelete(deleteFiles: Bool, addImportExclusion: Bool) async -> BulkOutcome? {
        await bulk { (client: any RadarrServicing, ids: [Int]) async throws(APIError) in
            try await client.deleteMovies(ids: ids, deleteFiles: deleteFiles, addImportExclusion: addImportExclusion)
        }
    }

    /// nil when another mass change is still running.
    private func bulk(_ call: @escaping @Sendable (any RadarrServicing, [Int]) async throws(APIError) -> Void) async -> BulkOutcome? {
        // One mass change at a time: a second one could land first and undo the first.
        guard !isBulkRunning else { return nil }
        guard !selection.ids.isEmpty else { return BulkOutcome() }
        isBulkRunning = true
        defer { isBulkRunning = false }
        let outcome = await MultiServerLoad.each(servers, ids: selection.ids, call)
        if let failure = outcome.failures.first {
            lastActionError = failure.error
            // Only the picks on the servers that failed stay, so a retry doesn't resend the rest.
            let failed = Set(outcome.failures.map(\.server.id))
            selection.ids = selection.ids.filter { failed.contains($0.server) }
        } else {
            selection.end()
        }
        await load()
        return outcome
    }

    /// Replaces one movie after an edit elsewhere (for example the detail screen).
    public func replace(_ movie: Movie, on server: UUID) {
        update(ServedID(server: server, item: movie.id)) { $0 = movie }
    }

    private func update(_ id: ServedID, _ change: (inout Movie) -> Void) {
        guard var list = state.value, let index = list.firstIndex(where: { $0.id == id }) else { return }
        change(&list[index].item)
        switch state {
        case let .failed(error, _): state = .failed(error, previous: list)
        case .loading: state = .loading(previous: list)
        default: state = .loaded(list)
        }
    }
}

@MainActor
@Observable
public final class MovieDetailModel {
    public private(set) var movie: Loadable<Movie> = .idle
    public private(set) var files: [MovieFile] = []
    public private(set) var extras: [ExtraFile] = []
    /// The movie's place in the queue, kept fresh by `refreshDownloads()` while the screen is open.
    public private(set) var download: DownloadState?
    public var selection = FileSelection()
    public var lastActionError: APIError?

    @ObservationIgnored public let movieID: Int
    @ObservationIgnored public let client: any RadarrServicing
    @ObservationIgnored private let writes = SerialQueue()

    public init(movieID: Int, client: any RadarrServicing) {
        self.movieID = movieID
        self.client = client
    }

    public func load() async {
        let previous = movie.value
        movie = .loading(previous: previous)
        do {
            async let movieTask = client.movie(id: movieID)
            async let filesTask = client.movieFiles(movieID: movieID)
            async let extrasTask = try? client.extraFiles(movieID: movieID)
            let (loaded, loadedFiles) = try await (movieTask, filesTask)
            extras = await extrasTask ?? []
            files = loadedFiles
            selection.prune(to: Set(loadedFiles.map(\.id)))
            // The screen only offers Select for two or more files.
            if loadedFiles.count < 2 { selection.end() }
            movie = .loaded(loaded)
        } catch let error as APIError {
            movie = error == .cancelled || Task.isCancelled ? .restoring(previous) : .failed(error, previous: previous)
        } catch {
            movie = Task.isCancelled || error is CancellationError
                ? .restoring(previous) : .failed(.unreachable(error.localizedDescription), previous: previous)
        }
    }

    /// Pull to refresh: has the server check its download clients now (the web UI's Queue refresh),
    /// then reads this screen's queue, so the status is current rather than up to a minute old.
    public func refreshFromDownloadClient() async {
        let client = client
        await refreshDownloadClients(
            start: { () async throws(APIError) -> Int? in try await client.refreshMonitoredDownloads() },
            status: { id async throws(APIError) in try await client.commandStatus(id: id) }
        )
        await refreshDownloads()
    }

    /// Asks the server whether this movie is downloading. A failed ask keeps what was known, quietly.
    /// When the download leaves the queue, the movie reloads once to show its file.
    public func refreshDownloads() async {
        let records: [RadarrQueueRecord]
        do { records = try await client.queueDetails(movieID: movieID) } catch { return }
        let next = DownloadState.byID(records, id: { $0.movieId ?? $0.movie?.id }) {
            downloadState(status: $0.status, trackedDownloadState: $0.trackedDownloadState, size: $0.size, sizeleft: $0.sizeleft, timeleft: $0.timeleft)
        }[movieID]
        let left = download != nil && next == nil
        // Keep the old state until the reload lands, so a cut-short or failed reload is tried again next poll.
        if left {
            await load()
            if Task.isCancelled { return }
            if case .failed = movie { return }
        }
        download = next
    }

    public func toggleMonitored() async {
        await writes.run { await self.performToggleMonitored() }
    }

    private func performToggleMonitored() async {
        guard var current = movie.value else { return }
        let original = current
        current.monitored.toggle()
        movie = .loaded(current)
        do {
            try await client.setMovieMonitored(id: movieID, current.monitored)
        } catch {
            movie = .loaded(original)
            lastActionError = error
        }
    }

    public func search() async {
        do { try await client.searchMovie(id: movieID) } catch { lastActionError = error }
    }

    /// Saves the Edit Movie form. An unchanged draft sends nothing.
    public func save(_ draft: MovieEditDraft, moveFiles: Bool) async -> Bool {
        guard !draft.isEmpty else { return true }
        do {
            try await client.updateMovie(id: movieID, draft, moveFiles: moveFiles)
        } catch {
            lastActionError = error
            return false
        }
        await load()
        return true
    }

    /// Saves an edit to files. Like a delete: on success the selection ends; either way the screen reloads.
    public func updateFiles(ids: [Int], with edit: FileEdit) async -> Bool {
        do {
            try await client.updateMovieFiles(ids: ids, with: edit)
        } catch {
            lastActionError = error
            await load()
            return false
        }
        selection.end()
        await load()
        return true
    }

    /// Deletes files from disk. On success the selection ends and the movie reloads.
    public func deleteFiles(ids: [Int]) async -> Bool {
        do {
            try await client.deleteMovieFiles(ids: ids)
        } catch {
            // A bulk delete can fail partway, so reload to show what's really left. The reload prunes
            // the selection to the files still there, and ends it when fewer than two are left.
            lastActionError = error
            await load()
            return false
        }
        selection.end()
        await load()
        return true
    }

    public func delete(deleteFiles: Bool) async -> Bool {
        do {
            try await client.deleteMovie(id: movieID, deleteFiles: deleteFiles)
            return true
        } catch {
            lastActionError = error
            return false
        }
    }
}
