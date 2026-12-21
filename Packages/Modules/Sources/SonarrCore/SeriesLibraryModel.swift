import Core
import Foundation
import LibraryManagerCore
import Observation

/// The Series list for one or more ticked Sonarr servers. Every row carries its server, so the
/// same show on two servers is two rows, and every action goes to the row's own server.
@MainActor
@Observable
public final class SeriesLibraryModel {
    public private(set) var state: Loadable<[Served<Series>]> = .idle
    /// Ticked servers that didn't answer on the last load, while others did.
    public private(set) var failures: [ServerFailure] = []
    /// Items with anything in the download queue, shown in purple like the web UI, with how many new
    /// pieces each is getting (Sonarr: episodes without a file yet; 0 elsewhere). Read on each load.
    public private(set) var downloading: [ServedID: Int] = [:]
    public var query = ""
    public var filter: SeriesFilterOption = .all
    public var sort: SeriesSortOption = .title
    public var lastActionError: APIError?
    /// Select mode for the mass editor.
    public var selection = ItemSelection<ServedID>()
    /// True while a mass edit or delete is being sent and the list reloads.
    public private(set) var isBulkRunning = false

    @ObservationIgnored public let servers: [ServerClient<any SonarrServicing>]
    @ObservationIgnored private let writes = SerialQueue()

    public init(servers: [ServerClient<any SonarrServicing>]) {
        self.servers = servers
    }

    public var visible: [Served<Series>] {
        SeriesFilter.apply(state.value ?? [], query: query, filter: filter, sort: sort)
    }

    public func client(for server: UUID) -> (any SonarrServicing)? {
        servers.first { $0.tag.id == server }?.client
    }

    public func load() async {
        let previous = state.value
        state = .loading(previous: previous)
        do throws(APIError) {
            let result = try await MultiServerLoad.all(servers) { (client: any SonarrServicing) async throws(APIError) -> [Series] in
                try await client.series()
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
            downloading = await queuedItems(on: servers, queue: { (client: any SonarrServicing) async throws(APIError) -> [SonarrQueueRecord] in try await client.queue() }, item: { $0.seriesId ?? $0.series?.id },
                                          newPiece: { $0.episode?.hasFile == true ? nil : ($0.episodeId ?? $0.episode?.id) })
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
            try await client.setSeriesMonitored(id: id.item, target)
        } catch {
            update(id) { $0.monitored = current.item.monitored }
            lastActionError = error
        }
    }

    public func search(_ id: ServedID) async {
        do {
            try await client(for: id.server)?.searchSeries(id: id.item)
        } catch {
            lastActionError = error
        }
    }

    public func delete(_ id: ServedID, deleteFiles: Bool) async {
        do {
            try await client(for: id.server)?.deleteSeries(id: id.item, deleteFiles: deleteFiles)
            if let list = state.value { state = .loaded(list.filter { $0.id != id }) }
        } catch {
            lastActionError = error
        }
    }

    /// Selects every series the search and filter show; earlier picks that are hidden stay selected.
    public func selectAllVisible() {
        selection.ids.formUnion(visible.map(\.id))
    }

    /// The selected series: the shown ones in list order, then any hidden by search or filter.
    public var selectedSeries: [Served<Series>] {
        let shown = visible.filter { selection.ids.contains($0.id) }
        let shownIDs = Set(shown.map(\.id))
        let hidden = (state.value ?? []).filter { selection.ids.contains($0.id) && !shownIDs.contains($0.id) }
        return shown + hidden
    }

    /// The servers the selection is on. Profile, folder and tags need exactly one.
    public var selectedServers: Set<UUID> { Set(selection.ids.map(\.server)) }

    /// Applies one change to every selected series, one request per server. Select mode ends
    /// when every server succeeded; either way the list reloads.
    public func bulkEdit(_ edit: SeriesBulkEdit) async -> BulkOutcome? {
        await bulk { (client: any SonarrServicing, ids: [Int]) async throws(APIError) in try await client.editSeries(ids: ids, edit) }
    }

    /// Removes every selected series from the library.
    public func bulkDelete(deleteFiles: Bool, addImportListExclusion: Bool) async -> BulkOutcome? {
        await bulk { (client: any SonarrServicing, ids: [Int]) async throws(APIError) in
            try await client.deleteSeries(ids: ids, deleteFiles: deleteFiles, addImportListExclusion: addImportListExclusion)
        }
    }

    /// nil when another mass change is still running.
    private func bulk(_ call: @escaping @Sendable (any SonarrServicing, [Int]) async throws(APIError) -> Void) async -> BulkOutcome? {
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

    /// Replaces one series after an edit elsewhere (for example the detail screen).
    public func replace(_ series: Series, on server: UUID) {
        update(ServedID(server: server, item: series.id)) { $0 = series }
    }

    private func update(_ id: ServedID, _ change: (inout Series) -> Void) {
        guard var list = state.value, let index = list.firstIndex(where: { $0.id == id }) else { return }
        change(&list[index].item)
        switch state {
        case let .failed(error, _): state = .failed(error, previous: list)
        case .loading: state = .loading(previous: list)
        default: state = .loaded(list)
        }
    }
}
