import Core
import Foundation

/// Every Tracearr call Foyer makes. Models depend on this, so tests can fake it.
public protocol TracearrServicing: Sendable {
    func servers() async throws(APIError) -> TracearrServers
    func streams() async throws(APIError) -> TracearrStreams
    func today(timeZone: TimeZone) async throws(APIError) -> TracearrToday
    func history(cursor: String?, userID: String?) async throws(APIError) -> TracearrPage<TracearrPlay>
    func violations(cursor: String?) async throws(APIError) -> TracearrPage<TracearrViolation>
    func violation(id: String) async throws(APIError) -> TracearrViolation
    func users() async throws(APIError) -> [TracearrUser]
    /// Ends a stream; `message` (when not blank) is shown to the viewer.
    func stopStream(id: String, message: String?) async throws(APIError)
    func activity(period: TracearrPeriod, timeZone: TimeZone) async throws(APIError) -> TracearrActivity
    func libraries() async throws(APIError) -> [TracearrLibrary]
    /// The five most played of a kind over the last `days`.
    func topMedia(kind: TracearrTopMedia.Kind, days: Int) async throws(APIError) -> [TracearrTopMedia]
    func userStats(id: String) async throws(APIError) -> TracearrUserStats
    /// A title and the libraries it's in, for its poster.
    func media(id: String) async throws(APIError) -> TracearrMedia
}

/// Talks to Tracearr's public API with its key (`Authorization: Bearer trr_pub_…`): v2 for
/// everything it has, v1 for today's numbers and stopping a stream, which v2 lacks.
public struct TracearrClient: TracearrServicing {
    let http: HTTPClient
    /// The key goes out only as the bearer token, never as `X-Api-Key`.
    let connection: Connection
    let key: String

    static let v2 = "api/v2/public/"
    static let v1 = "api/v1/public/"
    static let pageSize = 50

    public init(http: HTTPClient, baseURL: URL, key: String) {
        self.http = http
        self.connection = Connection(baseURL: baseURL, apiKey: "")
        self.key = key
    }

    private func send<R>(_ endpoint: Endpoint<R>) async throws(APIError) -> R {
        var endpoint = endpoint
        endpoint.headers["Authorization"] = "Bearer \(key)"
        return try await http.send(endpoint, on: connection)
    }

    private static func page(_ cursor: String?, size: Int = pageSize) -> [URLQueryItem] {
        [URLQueryItem(name: "pageSize", value: String(size))] + (cursor.map { [URLQueryItem(name: "cursor", value: $0)] } ?? [])
    }

    public func servers() async throws(APIError) -> TracearrServers {
        try await send(.json(.get, Self.v2 + "servers"))
    }

    public func streams() async throws(APIError) -> TracearrStreams {
        try await send(.json(.get, Self.v2 + "streams"))
    }

    public func today(timeZone: TimeZone) async throws(APIError) -> TracearrToday {
        try await send(.json(.get, Self.v1 + "stats/today", query: [URLQueryItem(name: "timezone", value: timeZone.identifier)]))
    }

    public func history(cursor: String?, userID: String?) async throws(APIError) -> TracearrPage<TracearrPlay> {
        let user = userID.map { [URLQueryItem(name: "user_id", value: $0)] } ?? []
        return try await send(.json(.get, Self.v2 + "history", query: Self.page(cursor) + user))
    }

    public func violations(cursor: String?) async throws(APIError) -> TracearrPage<TracearrViolation> {
        try await send(.json(.get, Self.v2 + "violations", query: Self.page(cursor)))
    }

    public func violation(id: String) async throws(APIError) -> TracearrViolation {
        try await send(.json(.get, Self.v2 + "violations/\(id)"))
    }

    /// Everyone, sorted by name; at most five pages of 100.
    public func users() async throws(APIError) -> [TracearrUser] {
        var users: [TracearrUser] = []
        var cursor: String?
        for _ in 0..<5 {
            let page: TracearrPage<TracearrUser> = try await send(.json(.get, Self.v2 + "users", query: Self.page(cursor, size: 100)))
            users += page.items
            guard let next = page.nextCursor else { break }
            cursor = next
        }
        return users.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public func activity(period: TracearrPeriod, timeZone: TimeZone) async throws(APIError) -> TracearrActivity {
        try await send(.json(.get, Self.v1 + "activity", query: [
            URLQueryItem(name: "period", value: period.rawValue), URLQueryItem(name: "timezone", value: timeZone.identifier),
        ]))
    }

    public func libraries() async throws(APIError) -> [TracearrLibrary] {
        let response: TracearrLibraries = try await send(.json(.get, Self.v2 + "libraries"))
        return response.libraries
    }

    public func topMedia(kind: TracearrTopMedia.Kind, days: Int) async throws(APIError) -> [TracearrTopMedia] {
        let page: TracearrPage<TracearrTopMedia> = try await send(.json(.get, Self.v2 + "top-media", query: [
            URLQueryItem(name: "media_type", value: kind.rawValue), URLQueryItem(name: "days", value: String(days)),
            URLQueryItem(name: "pageSize", value: "5"),
        ]))
        return page.items
    }

    public func userStats(id: String) async throws(APIError) -> TracearrUserStats {
        try await send(.json(.get, Self.v2 + "users/\(id)/stats"))
    }

    public func media(id: String) async throws(APIError) -> TracearrMedia {
        try await send(.json(.get, Self.v2 + "media/\(id)"))
    }

    public func stopStream(id: String, message: String?) async throws(APIError) {
        struct Body: Encodable, Sendable { let reason: String? }
        let reason = message?.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = Body(reason: reason?.isEmpty == false ? reason : nil)
        _ = try await send(Endpoint<JSONValue>.raw(.post, Self.v1 + "streams/\(id)/terminate", body: body))
    }
}

public enum TracearrStopError {
    /// The stream ended before Stop reached it: 404 (not active any more) or 409 (already stopped).
    public static func alreadyEnded(_ error: APIError) -> Bool {
        switch error {
        case .notFound: true
        case .server(status: 409, _): true
        default: false
        }
    }
}
