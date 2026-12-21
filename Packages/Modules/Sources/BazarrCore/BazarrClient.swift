import Core
import Foundation

/// Every Bazarr call the screens need. Models depend on this, so tests can fake it.
public protocol BazarrServicing: Sendable {
    func status() async throws(APIError) -> String
    /// Nil when Bazarr hasn't picked the movie up from Radarr yet.
    func movie(radarrID: Int) async throws(APIError) -> BazarrSubtitleState?
    func episodes(seriesID: Int) async throws(APIError) -> [BazarrEpisodeState]
    /// Nil when Bazarr hasn't picked the episode up from Sonarr yet.
    func episode(id: Int) async throws(APIError) -> BazarrEpisodeState?
    func seriesProfileID(seriesID: Int) async throws(APIError) -> Int?
    func search(_ item: BazarrItem, language: BazarrLanguage) async throws(APIError)
    /// Searches every missing language of one movie or episode.
    func searchMissing(_ item: BazarrItem) async throws(APIError)
    func searchMissing(seriesID: Int) async throws(APIError)
    /// Searches everything Bazarr wants, for all movies or all series.
    func searchAllWanted(movies: Bool) async throws(APIError)
    func providers(for item: BazarrItem) async throws(APIError) -> [BazarrProviderResult]
    func download(_ result: BazarrProviderResult, for item: BazarrItem) async throws(APIError)
    func delete(_ subtitle: BazarrSubtitle, of item: BazarrItem) async throws(APIError)
    func sync(_ subtitle: BazarrSubtitle, of item: BazarrItem) async throws(APIError)
    /// How many jobs Bazarr has pending or running.
    func busyJobs() async throws(APIError) -> Int
    func profiles() async throws(APIError) -> [BazarrProfile]
    /// Nil clears the profile. An episode's profile is its series' profile.
    func setProfile(_ id: Int?, for item: BazarrItem) async throws(APIError)
    func wantedEpisodes(start: Int, length: Int) async throws(APIError) -> BazarrPage<BazarrWantedEpisode>
    func wantedMovies(start: Int, length: Int) async throws(APIError) -> BazarrPage<BazarrWantedMovie>
}

public struct BazarrClient: BazarrServicing {
    let http: HTTPClient
    let connection: Connection

    public init(http: HTTPClient, connection: Connection) {
        self.http = http
        self.connection = connection
    }

    /// Bazarr answers a search only when it's done, which can take minutes.
    static let slowTimeout: TimeInterval = 300

    public func status() async throws(APIError) -> String {
        try await http.send(Endpoint<Envelope<Status>>.json(.get, "api/system/status"), on: connection).data.version
    }

    public func movie(radarrID: Int) async throws(APIError) -> BazarrSubtitleState? {
        let reply = try await http.send(Endpoint<Envelope<[RawMovie]>>.json(.get, "api/movies", query: [item("radarrid[]", radarrID)]), on: connection)
        return reply.data.first?.state
    }

    public func episodes(seriesID: Int) async throws(APIError) -> [BazarrEpisodeState] {
        try await http.send(Endpoint<Envelope<[RawEpisode]>>.json(.get, "api/episodes", query: [item("seriesid[]", seriesID)]), on: connection)
            .data.map(\.episodeState)
    }

    public func episode(id: Int) async throws(APIError) -> BazarrEpisodeState? {
        try await http.send(Endpoint<Envelope<[RawEpisode]>>.json(.get, "api/episodes", query: [item("episodeid[]", id)]), on: connection)
            .data.first { $0.sonarrEpisodeId == id }?.episodeState
    }

    public func seriesProfileID(seriesID: Int) async throws(APIError) -> Int? {
        try await http.send(Endpoint<Envelope<[RawSeries]>>.json(.get, "api/series", query: [item("seriesid[]", seriesID)]), on: connection)
            .data.first?.profileId
    }

    public func search(_ item: BazarrItem, language: BazarrLanguage) async throws(APIError) {
        _ = try await http.send(Self.searchEndpoint(item, language: language), on: connection)
    }

    public func searchMissing(_ item: BazarrItem) async throws(APIError) {
        switch item {
        case let .movie(radarrID):
            _ = try await http.send(Endpoint<EmptyResponse>.form(.patch, "api/movies", [self.item("radarrid", radarrID), field("action", "search-missing")], timeout: Self.slowTimeout), on: connection)
        case let .episode(_, episodeID):
            // Bazarr has no search-missing for one episode: search each missing language.
            for language in try await episode(id: episodeID)?.state.missing ?? [] {
                try await search(item, language: language)
            }
        }
    }

    public func searchMissing(seriesID: Int) async throws(APIError) {
        _ = try await http.send(Endpoint<EmptyResponse>.form(.patch, "api/series", [item("seriesid", seriesID), field("action", "search-missing")], timeout: Self.slowTimeout), on: connection)
    }

    public func searchAllWanted(movies: Bool) async throws(APIError) {
        _ = try await http.send(Endpoint<EmptyResponse>.form(.patch, movies ? "api/movies" : "api/series", [field("action", "search-wanted")], timeout: Self.slowTimeout), on: connection)
    }

    public func providers(for item: BazarrItem) async throws(APIError) -> [BazarrProviderResult] {
        try await http.send(Self.providersEndpoint(item), on: connection).data
    }

    public func download(_ result: BazarrProviderResult, for item: BazarrItem) async throws(APIError) {
        let path = if case .movie = item { "api/providers/movies" } else { "api/providers/episodes" }
        let fields = ids(item) + [
            field("provider", result.provider), field("subtitle", result.subtitle),
            flag("hi", result.hi), flag("forced", result.forced), flag("original_format", result.originalFormat),
        ]
        _ = try await http.send(Endpoint<EmptyResponse>.form(.post, path, fields, timeout: Self.slowTimeout), on: connection)
    }

    public func delete(_ subtitle: BazarrSubtitle, of item: BazarrItem) async throws(APIError) {
        guard let path = subtitle.path else { throw .notFound }
        let fields = ids(item) + languageFields(subtitle.language) + [field("path", path)]
        _ = try await http.send(Endpoint<EmptyResponse>.form(.delete, subtitlesPath(item), fields), on: connection)
    }

    public func sync(_ subtitle: BazarrSubtitle, of item: BazarrItem) async throws(APIError) {
        guard let path = subtitle.path else { throw .notFound }
        let (type, id): (String, Int) = switch item {
        case let .movie(radarrID): ("movie", radarrID)
        case let .episode(_, episodeID): ("episode", episodeID)
        }
        let fields = [
            field("action", "sync"), field("language", subtitle.code2), field("path", path),
            field("type", type), self.item("id", id), flag("forced", subtitle.forced), flag("hi", subtitle.hi),
        ]
        _ = try await http.send(Endpoint<EmptyResponse>.form(.patch, "api/subtitles", fields, timeout: Self.slowTimeout), on: connection)
    }

    public func busyJobs() async throws(APIError) -> Int {
        var count = 0
        for status in ["pending", "running"] {
            let reply = try await http.send(Endpoint<Envelope<[JSONValue]>>.json(.get, "api/system/jobs", query: [field("status", status)]), on: connection)
            count += reply.data.count
        }
        return count
    }

    public func profiles() async throws(APIError) -> [BazarrProfile] {
        try await http.send(Endpoint<[BazarrProfile]>.json(.get, "api/system/languages/profiles"), on: connection)
    }

    public func setProfile(_ id: Int?, for item: BazarrItem) async throws(APIError) {
        let profile = field("profileid", id.map(String.init) ?? "none")
        switch item {
        case let .movie(radarrID):
            _ = try await http.send(Endpoint<EmptyResponse>.form(.post, "api/movies", [self.item("radarrid", radarrID), profile]), on: connection)
        case let .episode(seriesID, _):
            _ = try await http.send(Endpoint<EmptyResponse>.form(.post, "api/series", [self.item("seriesid", seriesID), profile]), on: connection)
        }
    }

    public func wantedEpisodes(start: Int, length: Int) async throws(APIError) -> BazarrPage<BazarrWantedEpisode> {
        let reply = try await http.send(Endpoint<Envelope<[RawWantedEpisode]>>.json(.get, "api/episodes/wanted", query: [item("start", start), item("length", length)]), on: connection)
        return BazarrPage(items: reply.data.map(\.wanted), total: reply.total ?? reply.data.count)
    }

    public func wantedMovies(start: Int, length: Int) async throws(APIError) -> BazarrPage<BazarrWantedMovie> {
        let reply = try await http.send(Endpoint<Envelope<[RawWantedMovie]>>.json(.get, "api/movies/wanted", query: [item("start", start), item("length", length)]), on: connection)
        return BazarrPage(items: reply.data.map(\.wanted), total: reply.total ?? reply.data.count)
    }
}

extension BazarrClient {
    static func searchEndpoint(_ item: BazarrItem, language: BazarrLanguage) -> Endpoint<EmptyResponse> {
        .form(.patch, subtitlesPath(item), ids(item) + languageFields(language), timeout: slowTimeout)
    }

    static func providersEndpoint(_ item: BazarrItem) -> Endpoint<Envelope<[BazarrProviderResult]>> {
        var endpoint: Endpoint<Envelope<[BazarrProviderResult]>> = switch item {
        case let .movie(radarrID): .json(.get, "api/providers/movies", query: [Self.item("radarrid", radarrID)])
        case let .episode(_, episodeID): .json(.get, "api/providers/episodes", query: [Self.item("episodeid", episodeID)])
        }
        endpoint.timeout = slowTimeout
        return endpoint
    }

    static func subtitlesPath(_ item: BazarrItem) -> String {
        if case .movie = item { "api/movies/subtitles" } else { "api/episodes/subtitles" }
    }

    static func ids(_ item: BazarrItem) -> [URLQueryItem] {
        switch item {
        case let .movie(radarrID): [Self.item("radarrid", radarrID)]
        case let .episode(seriesID, episodeID): [Self.item("seriesid", seriesID), Self.item("episodeid", episodeID)]
        }
    }

    static func languageFields(_ language: BazarrLanguage) -> [URLQueryItem] {
        [field("language", language.code2), flag("forced", language.forced), flag("hi", language.hi)]
    }

    static func item(_ name: String, _ value: Int) -> URLQueryItem { URLQueryItem(name: name, value: String(value)) }
    static func field(_ name: String, _ value: String) -> URLQueryItem { URLQueryItem(name: name, value: value) }
    /// Bazarr reads booleans as the strings "True" and "False".
    static func flag(_ name: String, _ value: Bool) -> URLQueryItem { URLQueryItem(name: name, value: value ? "True" : "False") }

    // Instance spellings, so call sites read the same as the static ones.
    func item(_ name: String, _ value: Int) -> URLQueryItem { Self.item(name, value) }
    func field(_ name: String, _ value: String) -> URLQueryItem { Self.field(name, value) }
    func flag(_ name: String, _ value: Bool) -> URLQueryItem { Self.flag(name, value) }
    func ids(_ item: BazarrItem) -> [URLQueryItem] { Self.ids(item) }
    func languageFields(_ language: BazarrLanguage) -> [URLQueryItem] { Self.languageFields(language) }
    func subtitlesPath(_ item: BazarrItem) -> String { Self.subtitlesPath(item) }
}

/// Bazarr wraps most replies in `{"data": …, "total": …}`.
struct Envelope<T: Decodable & Sendable>: Decodable, Sendable {
    let data: T
    let total: Int?
}

struct Status: Decodable, Sendable {
    let version: String
    enum CodingKeys: String, CodingKey { case version = "bazarr_version" }
}

struct RawMovie: Decodable, Sendable {
    let profileId: Int?
    let subtitles: [BazarrSubtitle]
    let missing: [BazarrLanguage]

    enum CodingKeys: String, CodingKey { case profileId, subtitles, missing = "missing_subtitles" }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        profileId = try? c.decodeIfPresent(Int.self, forKey: .profileId)
        subtitles = try c.decodeArray(BazarrSubtitle.self, forKey: .subtitles)
        missing = try c.decodeArray(BazarrLanguage.self, forKey: .missing)
    }

    var state: BazarrSubtitleState { BazarrSubtitleState(subtitles: subtitles, missing: missing, profileID: profileId) }
}

struct RawEpisode: Decodable, Sendable {
    let sonarrEpisodeId: Int
    let season: Int
    let episode: Int
    let title: String?
    let subtitles: [BazarrSubtitle]
    let missing: [BazarrLanguage]

    enum CodingKeys: String, CodingKey { case sonarrEpisodeId, season, episode, title, subtitles, missing = "missing_subtitles" }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sonarrEpisodeId = try c.decode(Int.self, forKey: .sonarrEpisodeId)
        season = try c.decodeIfPresent(Int.self, forKey: .season) ?? 0
        episode = try c.decodeIfPresent(Int.self, forKey: .episode) ?? 0
        title = try c.decodeIfPresent(String.self, forKey: .title)
        subtitles = try c.decodeArray(BazarrSubtitle.self, forKey: .subtitles)
        missing = try c.decodeArray(BazarrLanguage.self, forKey: .missing)
    }

    var episodeState: BazarrEpisodeState {
        BazarrEpisodeState(id: sonarrEpisodeId, season: season, episode: episode, title: title,
                           state: BazarrSubtitleState(subtitles: subtitles, missing: missing, profileID: nil))
    }
}

struct RawSeries: Decodable, Sendable {
    let profileId: Int?
}

struct RawWantedEpisode: Decodable, Sendable {
    let wanted: BazarrWantedEpisode

    enum CodingKeys: String, CodingKey {
        case seriesTitle, episodeTitle, sonarrSeriesId, sonarrEpisodeId
        case episodeNumber = "episode_number", missing = "missing_subtitles"
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        wanted = BazarrWantedEpisode(
            seriesID: try c.decode(Int.self, forKey: .sonarrSeriesId),
            episodeID: try c.decode(Int.self, forKey: .sonarrEpisodeId),
            seriesTitle: try c.decodeIfPresent(String.self, forKey: .seriesTitle) ?? "",
            episodeCode: try c.decodeIfPresent(String.self, forKey: .episodeNumber) ?? "",
            episodeTitle: try c.decodeIfPresent(String.self, forKey: .episodeTitle),
            missing: try c.decodeArray(BazarrLanguage.self, forKey: .missing)
        )
    }
}

struct RawWantedMovie: Decodable, Sendable {
    let wanted: BazarrWantedMovie

    enum CodingKeys: String, CodingKey { case title, radarrId, missing = "missing_subtitles" }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        wanted = BazarrWantedMovie(
            radarrID: try c.decode(Int.self, forKey: .radarrId),
            title: try c.decodeIfPresent(String.self, forKey: .title) ?? "",
            missing: try c.decodeArray(BazarrLanguage.self, forKey: .missing)
        )
    }
}
