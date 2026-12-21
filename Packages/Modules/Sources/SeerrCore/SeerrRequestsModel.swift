import Core
import Foundation
import Observation

/// One Seerr server: its name for banners, its address for posters, and its client.
public struct SeerrServer: Sendable {
    public let tag: ServerTag
    public let baseURL: URL
    public let client: any SeerrServicing

    public init(tag: ServerTag, baseURL: URL, client: any SeerrServicing) {
        self.tag = tag
        self.baseURL = baseURL
        self.client = client
    }

    /// One server's answer as a `Result`. Task groups return `(index, result)` and sort by
    /// index, the shape that stays right in optimised builds (see Tracearr).
    nonisolated static func result<Value: Sendable>(
        _ call: @Sendable () async throws(APIError) -> Value
    ) async -> Result<Value, APIError> {
        do { return .success(try await call()) } catch { return .failure(error) }
    }
}

public struct SeerrRowID: Hashable, Sendable {
    public let server: UUID
    public let request: Int
}

/// A request as a row shows it: its server, and its title when the lookup worked.
public struct SeerrRequestRow: Identifiable, Hashable, Sendable {
    public let server: ServerTag
    public let baseURL: URL
    public var request: SeerrRequest
    public var title: SeerrTitle?
    public var id: SeerrRowID { SeerrRowID(server: server.id, request: request.id) }

    public init(server: ServerTag, baseURL: URL, request: SeerrRequest, title: SeerrTitle?) {
        self.server = server
        self.baseURL = baseURL
        self.request = request
        self.title = title
    }

    /// The title's name, or "Unknown title" when its lookup failed.
    public var name: String { title?.name.isEmpty == false ? title!.name : "Unknown title" }

    /// "Movie", "Season 3" or "Seasons 1, 2".
    public var kindLine: String {
        guard request.type == .tv else { return "Movie" }
        switch request.seasons.count {
        case 0: return "Series"
        case 1: return "Season \(request.seasons[0])"
        default: return "Seasons " + request.seasons.map(String.init).joined(separator: ", ")
        }
    }
}

public enum SeerrActionResult: Equatable, Sendable {
    case done(String)
    case failed(String)
    case cancelled
}

/// Requests on every Seerr server, merged newest first, for Home's card (`pageSize` 3) and the
/// Requests screen. Each server pages on its own; a row shows only once no server that still
/// has pages could send one above it.
@MainActor
@Observable
public final class SeerrRequestsModel {
    public private(set) var state: Loadable<[SeerrRequestRow]> = .idle
    public private(set) var failures: [ServerFailure] = []
    /// Pending requests over every server that answered.
    public private(set) var pendingTotal = 0
    /// Rows with an action in flight; their buttons are off.
    public private(set) var busy: Set<SeerrRowID> = []
    public private(set) var filter: SeerrRequestFilter
    public private(set) var sort: SeerrRequestSort
    public private(set) var loadingMore = false

    @ObservationIgnored private let servers: [SeerrServer]
    @ObservationIgnored private let pageSize: Int
    @ObservationIgnored private var pages: [UUID: ServerPages] = [:]
    @ObservationIgnored private var titles: [TitleKey: SeerrTitle] = [:]
    @ObservationIgnored private var generation = 0

    struct ServerPages {
        var rows: [SeerrRequestRow] = []
        var skip = 0
        var hasMore = false
    }

    struct FirstPage: Sendable {
        let page: SeerrPage<SeerrRequest>
        let count: SeerrRequestCount
    }

    struct TitleKey: Hashable {
        let server: UUID
        let title: SeerrTitleID
    }

    public init(servers: [SeerrServer], filter: SeerrRequestFilter = .pending, sort: SeerrRequestSort = .added, pageSize: Int = 20) {
        self.servers = servers
        self.filter = filter
        self.sort = sort
        self.pageSize = pageSize
    }

    public var canLoadMore: Bool { pages.values.contains(where: \.hasMore) }
    /// Counts finished "load more" rounds, so the list's bottom spinner asks again after each one.
    public private(set) var pageLoads = 0

    public func setFilter(_ filter: SeerrRequestFilter) async {
        guard filter != self.filter else { return }
        self.filter = filter
        pages = [:]
        state = .loading(previous: nil)
        await load()
    }

    public func setSort(_ sort: SeerrRequestSort) async {
        guard sort != self.sort else { return }
        self.sort = sort
        pages = [:]
        state = .loading(previous: nil)
        await load()
    }

    /// Loads the first page of every server, and the pending counts.
    public func load() async {
        generation += 1
        let mine = generation
        let previous = state.value
        state = .loading(previous: previous)
        let (filter, sort, take) = (self.filter, self.sort, pageSize)
        let results = await withTaskGroup(of: (Int, Result<FirstPage, APIError>).self) { group in
            for (index, server) in servers.enumerated() {
                let client = server.client
                group.addTask {
                    (index, await SeerrServer.result { () throws(APIError) in
                        let page = try await client.requests(filter: filter, sort: sort, skip: 0, take: take)
                        let count = try await client.requestCount()
                        return FirstPage(page: page, count: count)
                    })
                }
            }
            var all: [(Int, Result<FirstPage, APIError>)] = []
            for await result in group { all.append(result) }
            return all.sorted { $0.0 < $1.0 }
        }
        guard mine == generation else { return }
        if results.contains(where: { if case .failure(.cancelled) = $0.1 { true } else { false } }) {
            state = .restoring(previous)
            return
        }
        var fresh: [UUID: ServerPages] = [:]
        var failures: [ServerFailure] = []
        var pending = 0
        var firstError: APIError?
        for (index, result) in results {
            let server = servers[index]
            switch result {
            case let .success(first):
                let (page, count) = (first.page, first.count)
                let rows = await rows(for: page.results, on: server)
                guard mine == generation else { return }
                fresh[server.tag.id] = ServerPages(rows: rows, skip: page.results.count, hasMore: page.results.count >= take && page.hasMore)
                pending += count.pending
            case let .failure(error):
                failures.append(ServerFailure(server: server.tag, error: error))
                firstError = firstError ?? error
            }
        }
        if Task.isCancelled {
            state = .restoring(previous)
            return
        }
        pages = fresh
        pendingTotal = pending
        if failures != self.failures { self.failures = failures }
        if fresh.isEmpty, let firstError {
            state = .failed(firstError, previous: previous)
        } else {
            state = .loaded(visibleRows())
        }
    }

    /// The next page of every server that has more.
    public func loadMore() async {
        // A reload replaces every page; a page asked for before it would leave a gap.
        if case .loading = state { return }
        guard canLoadMore, !loadingMore else { return }
        loadingMore = true
        defer { loadingMore = false }
        let mine = generation
        let (filter, sort, take) = (self.filter, self.sort, pageSize)
        let wanted = servers.enumerated().compactMap { index, server -> (Int, SeerrServer, Int)? in
            guard let pages = pages[server.tag.id], pages.hasMore else { return nil }
            return (index, server, pages.skip)
        }
        let results = await withTaskGroup(of: (Int, Result<SeerrPage<SeerrRequest>, APIError>).self) { group in
            for (index, server, skip) in wanted {
                let client = server.client
                group.addTask {
                    (index, await SeerrServer.result { () throws(APIError) in
                        try await client.requests(filter: filter, sort: sort, skip: skip, take: take)
                    })
                }
            }
            var all: [(Int, Result<SeerrPage<SeerrRequest>, APIError>)] = []
            for await result in group { all.append(result) }
            return all.sorted { $0.0 < $1.0 }
        }
        guard mine == generation else { return }
        for (index, result) in results {
            let server = servers[index]
            switch result {
            case let .success(page):
                let rows = await rows(for: page.results, on: server)
                guard mine == generation else { return }
                guard var current = pages[server.tag.id] else { continue }
                let seen = Set(current.rows.map(\.request.id))
                current.rows += rows.filter { !seen.contains($0.request.id) }
                current.skip += page.results.count
                current.hasMore = page.results.count >= take && page.hasMore
                pages[server.tag.id] = current
            case let .failure(error):
                if error == .cancelled { continue }
                // Stops paging this server until the next reload.
                pages[server.tag.id]?.hasMore = false
                if !failures.contains(where: { $0.server == server.tag }) {
                    failures.append(ServerFailure(server: server.tag, error: error))
                }
            }
        }
        state = .loaded(visibleRows())
        pageLoads += 1
    }

    public func approve(_ row: SeerrRequestRow) async -> SeerrActionResult {
        await act(on: row, verb: "Approved") { client, id async throws(APIError) -> Outcome in .updated(try await client.approve(id)) }
    }

    public func decline(_ row: SeerrRequestRow) async -> SeerrActionResult {
        await act(on: row, verb: "Declined") { client, id async throws(APIError) -> Outcome in .updated(try await client.decline(id)) }
    }

    public func retry(_ row: SeerrRequestRow) async -> SeerrActionResult {
        await act(on: row, verb: "Retrying") { client, id async throws(APIError) -> Outcome in .updated(try await client.retry(id)) }
    }

    public func delete(_ row: SeerrRequestRow) async -> SeerrActionResult {
        await act(on: row, verb: "Deleted request for") { client, id async throws(APIError) -> Outcome in
            try await client.deleteRequest(id)
            return .removed
        }
    }

    enum Outcome: Sendable {
        case updated(SeerrRequest)
        case removed
    }

    private func act(
        on row: SeerrRequestRow, verb: String,
        _ call: @escaping @Sendable (any SeerrServicing, Int) async throws(APIError) -> Outcome
    ) async -> SeerrActionResult {
        guard let server = servers.first(where: { $0.tag.id == row.server.id }), !busy.contains(row.id) else { return .cancelled }
        busy.insert(row.id)
        defer { busy.remove(row.id) }
        let client = server.client
        let id = row.request.id
        let result = await SeerrServer.result { () throws(APIError) in try await call(client, id) }
        switch result {
        case let .success(outcome):
            let wasPending = row.request.status == .pending
            switch outcome {
            case .removed:
                await remove(row.id)
            case let .updated(request):
                if filter == .pending, request.status != .pending {
                    await remove(row.id)
                } else {
                    replace(row.id, with: request)
                }
                if wasPending, request.status != .pending { pendingTotal = max(0, pendingTotal - 1) }
            }
            if case .removed = outcome, wasPending { pendingTotal = max(0, pendingTotal - 1) }
            return .done("\(verb) \(row.name)")
        case .failure(.cancelled):
            return .cancelled
        case let .failure(error):
            // Someone may have acted on it already: show its real state.
            await load()
            return .failed(error.userMessage)
        }
    }

    /// Drops a row, and fetches more when that leaves fewer than a page on screen (the Home
    /// card shows three; approving them shouldn't hide it while more wait).
    private func remove(_ id: SeerrRowID) async {
        pages[id.server]?.rows.removeAll { $0.request.id == id.request }
        // Later pages start one earlier now.
        if let skip = pages[id.server]?.skip { pages[id.server]?.skip = max(0, skip - 1) }
        state = .loaded(visibleRows())
        if visibleRows().count < pageSize, canLoadMore { await loadMore() }
    }

    private func replace(_ id: SeerrRowID, with request: SeerrRequest) {
        guard let index = pages[id.server]?.rows.firstIndex(where: { $0.request.id == id.request }),
              let old = pages[id.server]?.rows[index] else { return }
        let merged = request.media == nil
            ? SeerrRequest(id: request.id, status: request.status, type: old.request.type, is4k: request.is4k,
                           createdAt: request.createdAt ?? old.request.createdAt, updatedAt: request.updatedAt,
                           requestedBy: request.requestedBy ?? old.request.requestedBy, modifiedBy: request.modifiedBy,
                           seasons: request.seasons.isEmpty ? old.request.seasons : request.seasons, media: old.request.media)
            : request
        pages[id.server]?.rows[index].request = merged
        state = .loaded(visibleRows())
    }

    private func date(_ row: SeerrRequestRow) -> Date {
        (sort == .modified ? row.request.updatedAt : row.request.createdAt) ?? row.request.createdAt ?? .distantPast
    }

    /// Every loaded row, newest first, down to where every server with more pages has loaded.
    func visibleRows() -> [SeerrRequestRow] {
        let cutoff = pages.values.filter(\.hasMore).compactMap { pages in pages.rows.last.map { self.date($0) } }.max()
        let order = Dictionary(uniqueKeysWithValues: servers.enumerated().map { ($1.tag.id, $0) })
        return pages.values.flatMap(\.rows)
            .filter { row in cutoff.map { date(row) >= $0 } ?? true }
            .sorted { a, b in
                let (da, db) = (date(a), date(b))
                if da != db { return da > db }
                let (sa, sb) = (order[a.server.id] ?? 0, order[b.server.id] ?? 0)
                return sa != sb ? sa < sb : a.request.id > b.request.id
            }
    }

    /// Rows for one server's page, each title looked up once (a failed lookup leaves it nil).
    private func rows(for requests: [SeerrRequest], on server: SeerrServer) async -> [SeerrRequestRow] {
        let wanted = Set(requests.compactMap { request -> SeerrTitleID? in
            guard let tmdb = request.tmdbID else { return nil }
            let key = SeerrTitleID(type: request.type == .tv ? .tv : .movie, tmdbId: tmdb)
            return titles[TitleKey(server: server.tag.id, title: key)] == nil ? key : nil
        })
        let client = server.client
        let found = await withTaskGroup(of: (SeerrTitleID, SeerrTitle?).self) { group in
            for id in wanted {
                group.addTask { (id, try? await client.title(id)) }
            }
            var all: [(SeerrTitleID, SeerrTitle?)] = []
            for await pair in group { all.append(pair) }
            return all
        }
        for (id, title) in found {
            if let title, title.id == id { titles[TitleKey(server: server.tag.id, title: id)] = title }
        }
        return requests.map { request in
            let title = request.tmdbID.flatMap { tmdb in
                titles[TitleKey(server: server.tag.id, title: SeerrTitleID(type: request.type == .tv ? .tv : .movie, tmdbId: tmdb))]
            }
            return SeerrRequestRow(server: server.tag, baseURL: server.baseURL, request: request, title: title)
        }
    }
}
