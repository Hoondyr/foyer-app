import Core
import Foundation
import Observation

/// A paged server list, such as Wanted → Missing, from one or more ticked servers: loads pages
/// as the end scrolls into view, drops rows a shifted page repeats, and ignores pages from
/// before a reload. Several servers merge in the service's own order (see `MissingMerge`).
@MainActor
@Observable
public final class MissingList<Item: Identifiable & Sendable> where Item.ID == Int {
    public typealias Loader = @Sendable (_ server: UUID, _ page: Int, _ pageSize: Int) async throws(APIError) -> PagedRecords<Item>

    public private(set) var state: Loadable<[Served<Item>]> = .idle
    public private(set) var totalRecords = 0
    public private(set) var isLoadingMore = false
    public var loadMoreError: APIError?
    /// The server whose page failed, for "Couldn't load more from …".
    public private(set) var loadMoreServer: ServerTag?
    /// "Couldn't load more", naming the server when several are ticked.
    public var loadMoreTitle: String {
        guard servers.count > 1, let loadMoreServer else { return "Couldn't load more" }
        return "Couldn't load more from \(loadMoreServer.name)"
    }
    /// Ticked servers that didn't answer the last reload, while others did.
    public private(set) var failures: [ServerFailure] = []
    /// Counts finished load-mores, so a list can ask again when a page added no rows.
    public private(set) var pageLoads = 0
    /// Counts finished reloads, so a list asks for the next page again after one.
    public private(set) var reloads = 0

    @ObservationIgnored public let servers: [ServerTag]
    @ObservationIgnored private let pageSize: Int
    @ObservationIgnored private let order: @Sendable (Item, Item) -> Bool
    @ObservationIgnored private let loader: Loader
    @ObservationIgnored private var merge: MissingMerge<Item>
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var isReloading = false

    public init(servers: [ServerTag], pageSize: Int = 50, order: @escaping @Sendable (Item, Item) -> Bool, load: @escaping Loader) {
        self.servers = servers
        self.pageSize = pageSize
        self.order = order
        loader = load
        merge = MissingMerge(order: order)
    }

    public var hasMore: Bool {
        guard state.value != nil else { return false }
        return merge.hasMore
    }

    public func reload() async {
        generation += 1
        let current = generation
        isReloading = true
        isLoadingMore = false
        let previous = state.value
        state = .loading(previous: previous)
        let results = await fetch(servers.map { ($0, 1) })
        guard current == generation else { return }
        isReloading = false
        // A reload cancelled by SwiftUI (view gone, refresh restarted) is not an error.
        if results.contains(where: { $0.1.failure == .cancelled }) {
            state = .restoring(previous)
            return
        }
        let failed = results.compactMap { server, result in result.failure.map { ServerFailure(server: server, error: $0) } }
        if failed.count == servers.count, let first = failed.first {
            // The error screen says it all; an older banner would sit above it.
            failures = []
            state = .failed(first.error, previous: previous)
            return
        }
        var fresh = MissingMerge(order: order)
        for (server, result) in results {
            if case let .success(page) = result { fresh.append(page, from: server, pageSize: pageSize) }
        }
        merge = fresh
        failures = failed
        publish()
        loadMoreError = nil
        loadMoreServer = nil
        reloads += 1
    }

    public func loadMore() async {
        guard !isLoadingMore, !isReloading, hasMore else { return }
        let current = generation
        let lanes = merge.lanesToLoad
        let asks = servers.filter { lanes.contains($0.id) }.map { ($0, merge.nextPage($0.id)) }
        guard !asks.isEmpty else { return }
        isLoadingMore = true
        loadMoreError = nil
        loadMoreServer = nil
        let results = await fetch(asks)
        guard current == generation else { return }
        isLoadingMore = false
        var finished = false
        for (server, result) in results {
            switch result {
            case let .success(page):
                merge.append(page, from: server, pageSize: pageSize)
                finished = true
            case .failure(.cancelled):
                break
            case let .failure(error):
                if loadMoreError == nil {
                    loadMoreError = error
                    loadMoreServer = server
                }
                finished = true
            }
        }
        if finished { pageLoads += 1 }
        publish()
    }

    /// Runs `call` (an unmonitor request) and, only when it succeeds, drops the row.
    public func unmonitor(_ id: ServedID, using call: () async throws(APIError) -> Void) async throws(APIError) {
        try await call()
        merge.remove(id)
        publish()
    }

    private func publish() {
        state = .loaded(merge.visible)
        totalRecords = merge.totalRecords
    }

    /// Asks each server for one page at the same time, in server order. Each answer carries its
    /// own server (see `MultiServerLoad.perServer`).
    private func fetch(_ asks: [(ServerTag, Int)]) async -> [(ServerTag, Result<PagedRecords<Item>, APIError>)] {
        let loader = loader
        let size = pageSize
        let answers = await MultiServerLoad.perServer(asks.map { ServerClient(tag: $0.0, client: $0.1) }) {
            (ask: ServerClient<Int>) async throws(APIError) -> PagedRecords<Item> in
            var reply = try await loader(ask.tag.id, ask.client, size)
            // Paging follows the page asked for, whatever the server echoes back.
            reply.page = ask.client
            return reply
        }
        return answers.map { ($0.server, $0.result) }
    }
}

private extension Result where Failure == APIError {
    var failure: APIError? {
        if case let .failure(error) = self { return error }
        return nil
    }
}
