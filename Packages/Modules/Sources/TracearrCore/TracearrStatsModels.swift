import Core
import Foundation
import Observation

extension Loadable {
    /// Why the last load failed, while it shows as failed.
    public var failure: APIError? {
        if case let .failed(error, _) = self { return error }
        return nil
    }
}

/// The Stats tab: each section loads on its own, so one that fails (an older Tracearr without
/// `libraries`) still leaves the others.
@MainActor
@Observable
public final class StatsModel {
    public private(set) var period: TracearrPeriod
    public private(set) var activity: Loadable<TracearrActivity> = .idle
    public private(set) var libraries: Loadable<[TracearrLibrary]> = .idle
    public private(set) var topMovies: Loadable<[TracearrTopMedia]> = .idle
    public private(set) var topShows: Loadable<[TracearrTopMedia]> = .idle
    /// Most Watched posters by media id, filled in after the lists load.
    public private(set) var posters: [String: URL] = [:]
    /// Everyone Tracearr knows, for the People section.
    public private(set) var people: Loadable<[TracearrUser]> = .idle

    public let server: TracearrServer
    @ObservationIgnored private let timeZone: TimeZone

    public init(server: TracearrServer, period: TracearrPeriod = .month, timeZone: TimeZone = .current) {
        self.server = server
        self.period = period
        self.timeZone = timeZone
    }

    public var loaded: Bool {
        if case .idle = activity { return false }
        return true
    }

    public func load() async {
        async let periodic: Void = loadPeriodic()
        async let libs: Void = loadLibraries()
        async let users: Void = loadPeople()
        _ = await (periodic, libs, users)
    }

    private func loadPeople() async {
        let client = server.client
        Self.apply(await TracearrServer.result { () throws(APIError) in try await client.users() }, to: &people)
    }

    /// Posters for Most Watched titles not fetched yet; a title without one keeps none.
    private func loadPosters() async {
        let ids = ((topMovies.value ?? []) + (topShows.value ?? [])).map(\.id).filter { posters[$0] == nil }
        guard !ids.isEmpty else { return }
        let client = server.client, base = server.baseURL
        let found = await withTaskGroup(of: (String, URL?).self) { group in
            for id in Set(ids) {
                group.addTask { (id, await Self.poster(client: client, id: id, base: base)) }
            }
            var found: [String: URL] = [:]
            for await (id, url) in group { if let url { found[id] = url } }
            return found
        }
        posters.merge(found) { _, new in new }
    }

    nonisolated private static func poster(client: any TracearrServicing, id: String, base: URL) async -> URL? {
        let media = await TracearrServer.result { () throws(APIError) in try await client.media(id: id) }
        return (try? media.get())?.posterURL(base: base)
    }

    public func setPeriod(_ period: TracearrPeriod) async {
        guard period != self.period else { return }
        self.period = period
        await loadPeriodic()
    }

    private func loadPeriodic() async {
        let client = server.client, period = period, zone = timeZone
        async let a = TracearrServer.result { () throws(APIError) in try await client.activity(period: period, timeZone: zone) }
        async let m = TracearrServer.result { () throws(APIError) in try await client.topMedia(kind: .movies, days: period.days) }
        async let s = TracearrServer.result { () throws(APIError) in try await client.topMedia(kind: .shows, days: period.days) }
        let (activity, movies, shows) = await (a, m, s)
        guard period == self.period else { return }
        Self.apply(activity, to: &self.activity)
        Self.apply(movies, to: &topMovies)
        Self.apply(shows, to: &topShows)
        await loadPosters()
    }

    private func loadLibraries() async {
        let client = server.client
        Self.apply(await TracearrServer.result { () throws(APIError) in try await client.libraries() }, to: &libraries)
    }

    private static func apply<Value>(_ result: Result<Value, APIError>, to state: inout Loadable<Value>) {
        switch result {
        case let .success(value): state = .loaded(value)
        case let .failure(error):
            state = error == .cancelled ? .restoring(state.value) : .failed(error, previous: state.value)
        }
    }
}

/// A user's screen: their totals and genres, and their plays.
@MainActor
@Observable
public final class PersonModel {
    public let name: String
    public let userID: String
    public private(set) var stats: Loadable<TracearrUserStats> = .idle
    public let history: HistoryModel

    @ObservationIgnored private let server: TracearrServer

    public init(server: TracearrServer, userID: String, name: String) {
        self.server = server
        self.userID = userID
        self.name = name
        let client = server.client
        history = HistoryModel(fetch: { cursor, _ async throws(APIError) in try await client.history(cursor: cursor, userID: userID) })
        history.presetFilter(userID)
    }

    public func load() async {
        let client = server.client, id = userID
        async let s = TracearrServer.result { () throws(APIError) in try await client.userStats(id: id) }
        async let h: Void = history.loadFirst()
        let result = await s
        _ = await h
        switch result {
        case let .success(value): stats = .loaded(value)
        case let .failure(error): stats = error == .cancelled ? .restoring(stats.value) : .failed(error, previous: stats.value)
        }
    }
}
