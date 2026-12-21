import Core
import Foundation

/// Every Seerr call Foyer makes. Models depend on this, so tests can fake it.
public protocol SeerrServicing: Sendable {
    /// `checkUpdate` asks Seerr to look for a newer release.
    func status(checkUpdate: Bool) async throws(APIError) -> SeerrServerStatus
    /// Whether Seerr's image proxy answers (Settings > General > Enable Image Caching).
    func cachesImages() async throws(APIError) -> Bool
    func requests(filter: SeerrRequestFilter, sort: SeerrRequestSort, skip: Int, take: Int) async throws(APIError) -> SeerrPage<SeerrRequest>
    func requestCount() async throws(APIError) -> SeerrRequestCount
    func approve(_ id: Int) async throws(APIError) -> SeerrRequest
    func decline(_ id: Int) async throws(APIError) -> SeerrRequest
    func retry(_ id: Int) async throws(APIError) -> SeerrRequest
    func deleteRequest(_ id: Int) async throws(APIError)
    func title(_ id: SeerrTitleID) async throws(APIError) -> SeerrTitle
    /// Rotten Tomatoes and IMDb scores (movies only).
    func ratings(_ id: SeerrTitleID) async throws(APIError) -> SeerrRatings
    /// `type` nil is movies and shows together.
    func trending(page: Int, type: SeerrMediaType?) async throws(APIError) -> SeerrPage<SeerrTitle>
    /// Movies and shows only; people are dropped.
    func search(_ query: String, page: Int) async throws(APIError) -> SeerrPage<SeerrTitle>
    func arrServers(_ type: SeerrMediaType) async throws(APIError) -> [SeerrArrServer]
    func arrOptions(_ type: SeerrMediaType, serverID: Int) async throws(APIError) -> SeerrArrOptions
    func arrAddresses(_ type: SeerrMediaType) async throws(APIError) -> [SeerrArrAddress]
    func request(_ new: SeerrNewRequest) async throws(APIError) -> SeerrRequest
}

/// Talks to Seerr's `api/v1` with the key in `X-Api-Key`.
public struct SeerrClient: SeerrServicing {
    let http: HTTPClient
    let connection: Connection

    static let api = "api/v1/"

    public init(http: HTTPClient, connection: Connection) {
        self.http = http
        self.connection = connection
    }

    private func send<R>(_ endpoint: Endpoint<R>) async throws(APIError) -> R {
        try await http.send(endpoint, on: connection)
    }

    private static func service(_ type: SeerrMediaType) -> String { type == .tv ? "sonarr" : "radarr" }

    public func status(checkUpdate: Bool) async throws(APIError) -> SeerrServerStatus {
        let query = checkUpdate ? [URLQueryItem(name: "checkUpdateAvailable", value: "true")] : []
        return try await send(.json(.get, Self.api + "status", query: query))
    }

    public func cachesImages() async throws(APIError) -> Bool {
        struct Public: Decodable { let cacheImages: Bool? }
        let settings: Public = try await send(.json(.get, Self.api + "settings/public"))
        return settings.cacheImages ?? false
    }

    public func requests(filter: SeerrRequestFilter, sort: SeerrRequestSort, skip: Int, take: Int) async throws(APIError) -> SeerrPage<SeerrRequest> {
        let reply: RequestList = try await send(.json(.get, Self.api + "request", query: [
            URLQueryItem(name: "take", value: String(take)),
            URLQueryItem(name: "skip", value: String(skip)),
            URLQueryItem(name: "filter", value: filter.rawValue),
            URLQueryItem(name: "sort", value: sort.rawValue),
        ]))
        return SeerrPage(page: reply.pageInfo.page, pages: reply.pageInfo.pages, total: reply.pageInfo.results, results: reply.results)
    }

    public func requestCount() async throws(APIError) -> SeerrRequestCount {
        try await send(.json(.get, Self.api + "request/count"))
    }

    public func approve(_ id: Int) async throws(APIError) -> SeerrRequest {
        try await send(.json(.post, Self.api + "request/\(id)/approve"))
    }

    public func decline(_ id: Int) async throws(APIError) -> SeerrRequest {
        try await send(.json(.post, Self.api + "request/\(id)/decline"))
    }

    public func retry(_ id: Int) async throws(APIError) -> SeerrRequest {
        try await send(.json(.post, Self.api + "request/\(id)/retry"))
    }

    public func deleteRequest(_ id: Int) async throws(APIError) {
        _ = try await send(.empty(.delete, Self.api + "request/\(id)"))
    }

    public func title(_ id: SeerrTitleID) async throws(APIError) -> SeerrTitle {
        if id.type == .tv {
            let details: TVDetails = try await send(.json(.get, Self.api + "tv/\(id.tmdbId)"))
            return details.title
        }
        let details: MovieDetails = try await send(.json(.get, Self.api + "movie/\(id.tmdbId)"))
        return details.title
    }

    public func ratings(_ id: SeerrTitleID) async throws(APIError) -> SeerrRatings {
        guard id.type == .movie else { return SeerrRatings() }
        return try await send(.json(.get, Self.api + "movie/\(id.tmdbId)/ratingscombined"))
    }

    public func trending(page: Int, type: SeerrMediaType?) async throws(APIError) -> SeerrPage<SeerrTitle> {
        let reply: Results = try await send(.json(.get, Self.api + "discover/trending", query: [
            URLQueryItem(name: "page", value: String(page)),
            URLQueryItem(name: "mediaType", value: type?.rawValue ?? "all"),
        ]))
        return reply.page
    }

    public func search(_ query: String, page: Int) async throws(APIError) -> SeerrPage<SeerrTitle> {
        let reply: Results = try await send(.json(.get, Self.api + "search", query: [
            URLQueryItem(name: "query", value: query),
            URLQueryItem(name: "page", value: String(page)),
        ]))
        return reply.page
    }

    public func arrServers(_ type: SeerrMediaType) async throws(APIError) -> [SeerrArrServer] {
        try await send(.json(.get, Self.api + "service/" + Self.service(type)))
    }

    public func arrOptions(_ type: SeerrMediaType, serverID: Int) async throws(APIError) -> SeerrArrOptions {
        try await send(.json(.get, Self.api + "service/\(Self.service(type))/\(serverID)"))
    }

    public func arrAddresses(_ type: SeerrMediaType) async throws(APIError) -> [SeerrArrAddress] {
        try await send(.json(.get, Self.api + "settings/" + Self.service(type)))
    }

    public func request(_ new: SeerrNewRequest) async throws(APIError) -> SeerrRequest {
        try await send(.json(.post, Self.api + "request", body: new.body))
    }
}

struct RequestList: Decodable {
    struct PageInfo: Decodable {
        let page: Int
        let pages: Int
        let results: Int

        enum CodingKeys: String, CodingKey { case page, pages, results }

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            page = try c.decodeIfPresent(Int.self, forKey: .page) ?? 1
            pages = try c.decodeIfPresent(Int.self, forKey: .pages) ?? 1
            results = try c.decodeIfPresent(Int.self, forKey: .results) ?? 0
        }
    }

    let pageInfo: PageInfo
    let results: [SeerrRequest]

    enum CodingKeys: String, CodingKey { case pageInfo, results }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pageInfo = try c.decode(PageInfo.self, forKey: .pageInfo)
        // One odd request never sinks the page.
        results = try c.seerrArray(Lossy<SeerrRequest>.self, forKey: .results).compactMap(\.value)
    }
}

/// A discover or search page; people and undecodable entries are dropped.
struct Results: Decodable {
    let page: SeerrPage<SeerrTitle>

    enum CodingKeys: String, CodingKey { case page, totalPages, totalResults, results }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let titles = try c.seerrArray(Lossy<SeerrTitle>.self, forKey: .results).compactMap(\.value)
            .filter { $0.id.type == .movie || $0.id.type == .tv }
        page = SeerrPage(
            page: try c.decodeIfPresent(Int.self, forKey: .page) ?? 1,
            pages: try c.decodeIfPresent(Int.self, forKey: .totalPages) ?? 1,
            total: try c.decodeIfPresent(Int.self, forKey: .totalResults) ?? titles.count,
            results: titles
        )
    }
}

/// Movie details, which don't say their own type.
struct MovieDetails: Decodable {
    let title: SeerrTitle
    init(from decoder: any Decoder) throws { title = try SeerrTitle(from: decoder, type: .movie) }
}

/// TV details, which don't say their own type.
struct TVDetails: Decodable {
    let title: SeerrTitle
    init(from decoder: any Decoder) throws { title = try SeerrTitle(from: decoder, type: .tv) }
}

/// Decodes a value, or nil when it doesn't fit.
struct Lossy<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: any Decoder) throws {
        value = try? Value(from: decoder)
    }
}
