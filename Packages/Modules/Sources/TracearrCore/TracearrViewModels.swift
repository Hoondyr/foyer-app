import Core
import Foundation
import Observation

/// One Tracearr server: its name for banners, its address for posters, and its client.
public struct TracearrServer: Sendable {
    public let tag: ServerTag
    public let baseURL: URL
    public let client: any TracearrServicing

    public init(tag: ServerTag, baseURL: URL, client: any TracearrServicing) {
        self.tag = tag
        self.baseURL = baseURL
        self.client = client
    }

    /// One server's answer as a `Result`. The task groups call this rather than returning from
    /// inside a typed `do`/`catch` in the child task: on iOS release builds that shape handed
    /// back the wrong server index.
    nonisolated static func result<Value: Sendable>(
        _ call: @Sendable () async throws(APIError) -> Value
    ) async -> Result<Value, APIError> {
        do { return .success(try await call()) } catch { return .failure(error) }
    }
}

/// A stream or play as a row shows it, with the Tracearr server it came from.
public struct TracearrStreamRow: Identifiable, Hashable, Sendable {
    public let server: ServerTag
    public let stream: TracearrStream
    public let posterURL: URL?
    public var id: String { "\(server.id)/\(stream.id)" }

    public init(server: ServerTag, baseURL: URL, stream: TracearrStream) {
        self.server = server
        self.stream = stream
        self.posterURL = TracearrPoster.url(path: stream.posterPath, base: baseURL)
    }
}

/// What's playing on every Tracearr server, for Home's Now Playing card. A server that fails
/// keeps its last streams and is named in `failures`.
@MainActor
@Observable
public final class NowPlayingModel {
    public private(set) var rows: [TracearrStreamRow] = []
    public private(set) var failures: [ServerFailure] = []
    /// True once every server has answered or failed at least once.
    public private(set) var loaded = false

    @ObservationIgnored private let servers: [TracearrServer]
    @ObservationIgnored private var byServer: [UUID: [TracearrStreamRow]] = [:]

    public init(servers: [TracearrServer]) {
        self.servers = servers
    }

    public func load() async {
        let results = await withTaskGroup(of: (Int, Result<[TracearrStream], APIError>).self) { group in
            for (index, server) in servers.enumerated() {
                let client = server.client
                group.addTask { (index, await TracearrServer.result { () throws(APIError) in try await client.streams().streams }) }
            }
            var all: [(Int, Result<[TracearrStream], APIError>)] = []
            for await result in group { all.append(result) }
            return all.sorted { $0.0 < $1.0 }
        }
        var failures: [ServerFailure] = []
        for (index, result) in results {
            let server = servers[index]
            switch result {
            case let .success(streams):
                byServer[server.tag.id] = streams.map { TracearrStreamRow(server: server.tag, baseURL: server.baseURL, stream: $0) }
            case let .failure(error):
                if error == .cancelled { return }
                failures.append(ServerFailure(server: server.tag, error: error))
            }
        }
        let rows = byServer.values.flatMap(\.self).sorted { $0.stream.startedAt > $1.stream.startedAt }
        if rows != self.rows { self.rows = rows }
        if failures != self.failures { self.failures = failures }
        loaded = true
    }
}

/// Today's numbers added up over every Tracearr server, for Home's Today card.
@MainActor
@Observable
public final class TodayModel {
    public private(set) var today: TracearrToday?
    public private(set) var failures: [ServerFailure] = []
    public private(set) var loaded = false

    @ObservationIgnored private let servers: [TracearrServer]

    public init(servers: [TracearrServer]) {
        self.servers = servers
    }

    public func load(timeZone: TimeZone = .current) async {
        let results = await withTaskGroup(of: (Int, Result<TracearrToday, APIError>).self) { group in
            for (index, server) in servers.enumerated() {
                let client = server.client
                group.addTask { (index, await TracearrServer.result { () throws(APIError) in try await client.today(timeZone: timeZone) }) }
            }
            var all: [(Int, Result<TracearrToday, APIError>)] = []
            for await result in group { all.append(result) }
            return all.sorted { $0.0 < $1.0 }
        }
        var sum: TracearrToday?
        var failures: [ServerFailure] = []
        for (index, result) in results {
            switch result {
            case let .success(today): sum = sum.map { $0 + today } ?? today
            case let .failure(error):
                if error == .cancelled { return }
                failures.append(ServerFailure(server: servers[index].tag, error: error))
            }
        }
        // A refresh where every server failed keeps the last numbers.
        if let sum, sum != today { today = sum }
        if failures != self.failures { self.failures = failures }
        loaded = true
    }
}

public enum TracearrStopResult: Equatable, Sendable {
    case stopped
    /// The stream ended before the request reached it.
    case alreadyEnded
    case failed(APIError)
}

/// One Tracearr server's live streams, its media servers' health and today's numbers, for
/// the Media screen's Streams segment.
@MainActor
@Observable
public final class StreamsModel {
    public private(set) var state: Loadable<[TracearrStreamRow]> = .idle
    public private(set) var summary: TracearrStreamSummary?
    public private(set) var mediaServers: [TracearrMediaServer] = []
    public private(set) var today: TracearrToday?

    public let server: TracearrServer

    public init(server: TracearrServer) {
        self.server = server
    }

    public var rows: [TracearrStreamRow] { state.value ?? [] }

    /// One line per media server that needs attention.
    public var warnings: [String] { mediaServers.compactMap(\.problem) }

    /// Rows name their media server when Tracearr watches more than one.
    public var showsServerNames: Bool { mediaServers.filter { !$0.historical }.count > 1 }

    public func load() async {
        let previous = state.value
        state = .loading(previous: previous)
        let client = server.client
        // Health and today's numbers are extras: the list still shows when they fail.
        async let servers = try? client.servers()
        async let today = try? client.today(timeZone: .current)
        do throws(APIError) {
            let streams = try await client.streams()
            summary = streams.summary
            state = .loaded(streams.streams.map { TracearrStreamRow(server: server.tag, baseURL: server.baseURL, stream: $0) })
        } catch {
            state = error == .cancelled ? .restoring(previous) : .failed(error, previous: previous)
        }
        if let servers = await servers { mediaServers = servers.servers }
        if let today = await today { self.today = today }
    }

    public func stop(_ row: TracearrStreamRow, message: String?) async -> TracearrStopResult {
        do throws(APIError) {
            try await server.client.stopStream(id: row.stream.id, message: message)
            remove(row)
            return .stopped
        } catch {
            guard TracearrStopError.alreadyEnded(error) else { return .failed(error) }
            remove(row)
            return .alreadyEnded
        }
    }

    private func remove(_ row: TracearrStreamRow) {
        guard var rows = state.value else { return }
        rows.removeAll { $0.id == row.id }
        state = .loaded(rows)
    }
}

/// A cursor-paged list (History, Violations): the first page, then more as the list scrolls.
@MainActor
@Observable
public final class TracearrPagedModel<Item: Identifiable & Decodable & Sendable> {
    public typealias Fetch = @Sendable (_ cursor: String?, _ filter: String?) async throws(APIError) -> TracearrPage<Item>

    public private(set) var state: Loadable<[Item]> = .idle
    /// Why the last "more" page failed; the items already shown stay.
    public private(set) var pageError: APIError?
    public private(set) var loadingMore = false
    /// The History user filter (a Tracearr identity id), nil for everyone.
    public private(set) var filter: String?

    @ObservationIgnored private var nextCursor: String?
    @ObservationIgnored private let fetch: Fetch
    /// Drops pages from a load that a newer one replaced.
    @ObservationIgnored private var generation = 0

    public init(fetch: @escaping Fetch) {
        self.fetch = fetch
    }

    public var items: [Item] { state.value ?? [] }
    public var hasMore: Bool { nextCursor != nil }

    public func loadFirst() async {
        generation += 1
        let mine = generation
        let previous = state.value
        state = .loading(previous: previous)
        do throws(APIError) {
            let page = try await fetch(nil, filter)
            guard mine == generation else { return }
            nextCursor = page.nextCursor
            pageError = nil
            state = .loaded(page.items)
        } catch {
            guard mine == generation else { return }
            state = error == .cancelled ? .restoring(previous) : .failed(error, previous: previous)
        }
    }

    public func loadMore() async {
        guard let cursor = nextCursor, !loadingMore, case .loaded = state else { return }
        let mine = generation
        loadingMore = true
        defer { loadingMore = false }
        do throws(APIError) {
            let page = try await fetch(cursor, filter)
            guard mine == generation else { return }
            nextCursor = page.nextCursor
            pageError = nil
            // A play that moved between pages shows once.
            let known = Set(items.map(\.id))
            state = .loaded(items + page.items.filter { !known.contains($0.id) })
        } catch {
            guard mine == generation, error != .cancelled else { return }
            pageError = error
        }
    }

    /// Sets the filter before the first load (a user's own plays).
    public func presetFilter(_ filter: String?) {
        self.filter = filter
    }

    public func setFilter(_ filter: String?) async {
        guard filter != self.filter else { return }
        self.filter = filter
        nextCursor = nil
        state = .idle
        await loadFirst()
    }
}

public typealias HistoryModel = TracearrPagedModel<TracearrPlay>
public typealias ViolationsModel = TracearrPagedModel<TracearrViolation>

extension TracearrPagedModel where Item == TracearrPlay {
    public convenience init(server: TracearrServer) {
        let client = server.client
        self.init(fetch: { cursor, user async throws(APIError) in
            let page = try await client.history(cursor: cursor, userID: user)
            // The first page of everyone's history leads with what's playing now.
            guard cursor == nil, user == nil else { return page }
            let live = (try? await client.streams().streams) ?? []
            return TracearrPage(items: TracearrPlay.mergingLive(live, into: page.items), nextCursor: page.nextCursor)
        })
    }

    public var userID: String? { filter }

    public func setUser(_ id: String?) async { await setFilter(id) }
}

extension TracearrPagedModel where Item == TracearrViolation {
    public convenience init(server: TracearrServer) {
        let client = server.client
        self.init(fetch: { cursor, _ async throws(APIError) in try await client.violations(cursor: cursor) })
    }
}
