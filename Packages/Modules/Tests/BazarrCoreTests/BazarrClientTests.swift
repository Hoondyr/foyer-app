import Core
import Foundation
import TestSupport
import Testing
@testable import BazarrCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@Suite struct BazarrClientTests {
    let host = uniqueHost()
    var client: BazarrClient {
        BazarrClient(
            http: HTTPClient(session: StubURLProtocol.session()),
            connection: Connection(baseURL: URL(string: "https://\(host)/bazarr/")!, apiKey: "k")
        )
    }

    func load(_ name: String) throws -> Data { try fixture(name, in: .module) }

    func lastRequest(_ key: String) throws -> URLRequest {
        try #require(StubURLProtocol.requests(for: host).last { "\($0.httpMethod ?? "") \($0.url?.path ?? "")" == key })
    }

    /// The form body of the last request to `key`, as name → value.
    func form(_ key: String) throws -> [String: String] {
        let body = String(decoding: try #require(try lastRequest(key).httpBody), as: UTF8.self)
        var components = URLComponents()
        components.percentEncodedQuery = body
        return Dictionary((components.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { $1 })
    }

    func query(_ key: String) throws -> [String: String] {
        let url = try #require(try lastRequest(key).url)
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { $1 })
    }

    func empty(_ key: String) { StubURLProtocol.route(host: host, [key: .response(status: 204, body: Data())]) }

    let french = BazarrLanguage(name: "French", code2: "fr", forced: true, hi: false)

    @Test func decodesMovieState() async throws {
        StubURLProtocol.route(host: host, ["GET /bazarr/api/movies": .json(try load("movies"))])
        let state = try #require(try await client.movie(radarrID: 7))
        #expect(try query("GET /bazarr/api/movies")["radarrid[]"] == "7")
        #expect(state.subtitles.count == 2)
        #expect(state.subtitles[0].path == "/movies/Dune/Dune.en.srt")
        #expect(state.subtitles[1].isEmbedded)
        #expect(state.missing == [french])
        #expect(state.missing.first?.tag == "FR F")
        #expect(state.profileID == 2)
    }

    @Test func decodesOddMovie() async throws {
        StubURLProtocol.route(host: host, ["GET /bazarr/api/movies": .json(try load("movie_odd"))])
        let state = try #require(try await client.movie(radarrID: 8))
        #expect(state.subtitles.isEmpty)
        #expect(state.profileID == nil)
        #expect(state.missing.first?.tag == "DE HI")
    }

    @Test func movieNotSyncedIsNil() async throws {
        StubURLProtocol.route(host: host, ["GET /bazarr/api/movies": .json(Data(#"{"data": [], "total": 0}"#.utf8))])
        #expect(try await client.movie(radarrID: 9) == nil)
    }

    @Test func decodesEpisodesWithMissingKeys() async throws {
        StubURLProtocol.route(host: host, ["GET /bazarr/api/episodes": .json(try load("episodes"))])
        let episodes = try await client.episodes(seriesID: 3)
        #expect(try query("GET /bazarr/api/episodes")["seriesid[]"] == "3")
        #expect(episodes.map(\.id) == [31, 32])
        #expect(episodes[0].state.subtitles.first?.tag == "EN")
        #expect(episodes[1].state.subtitles.isEmpty)
        #expect(episodes[1].state.missing.map(\.code2) == ["en"])
        #expect(episodes[1].title == nil)
        #expect(episodes[1].season == 1 && episodes[1].episode == 2)
    }

    @Test func decodesSingleEpisode() async throws {
        StubURLProtocol.route(host: host, ["GET /bazarr/api/episodes": .json(try load("episodes"))])
        let episode = try await client.episode(id: 31)
        #expect(try query("GET /bazarr/api/episodes")["episodeid[]"] == "31")
        #expect(episode?.id == 31)
    }

    @Test func readsSeriesProfile() async throws {
        StubURLProtocol.route(host: host, ["GET /bazarr/api/series": .json(try load("series"))])
        #expect(try await client.seriesProfileID(seriesID: 3) == 4)
        #expect(try query("GET /bazarr/api/series")["seriesid[]"] == "3")
    }

    @Test func searchSendsPatchForm() async throws {
        empty("PATCH /bazarr/api/movies/subtitles")
        try await client.search(.movie(radarrID: 7), language: french)
        #expect(try form("PATCH /bazarr/api/movies/subtitles") == ["radarrid": "7", "language": "fr", "forced": "True", "hi": "False"])
    }

    @Test func episodeSearchCarriesSeriesAndEpisode() async throws {
        empty("PATCH /bazarr/api/episodes/subtitles")
        try await client.search(.episode(seriesID: 3, episodeID: 32), language: BazarrLanguage(name: "English", code2: "en"))
        #expect(try form("PATCH /bazarr/api/episodes/subtitles") == ["seriesid": "3", "episodeid": "32", "language": "en", "forced": "False", "hi": "False"])
    }

    @Test func movieSearchMissingUsesAction() async throws {
        empty("PATCH /bazarr/api/movies")
        try await client.searchMissing(.movie(radarrID: 7))
        #expect(try form("PATCH /bazarr/api/movies") == ["radarrid": "7", "action": "search-missing"])
    }

    @Test func episodeSearchMissingSearchesEachMissingLanguage() async throws {
        StubURLProtocol.route(host: host, [
            "GET /bazarr/api/episodes": .json(try load("episodes")),
            "PATCH /bazarr/api/episodes/subtitles": .response(status: 204, body: Data()),
        ])
        try await client.searchMissing(.episode(seriesID: 3, episodeID: 32))
        #expect(try query("GET /bazarr/api/episodes")["episodeid[]"] == "32")
        let patches = StubURLProtocol.requests(for: host).filter { $0.httpMethod == "PATCH" }
        #expect(patches.count == 1)
        #expect(try form("PATCH /bazarr/api/episodes/subtitles")["language"] == "en")
    }

    @Test func seriesSearchMissingUsesAction() async throws {
        empty("PATCH /bazarr/api/series")
        try await client.searchMissing(seriesID: 3)
        #expect(try form("PATCH /bazarr/api/series") == ["seriesid": "3", "action": "search-missing"])
    }

    @Test func searchAllWantedHasNoID() async throws {
        empty("PATCH /bazarr/api/movies")
        try await client.searchAllWanted(movies: true)
        #expect(try form("PATCH /bazarr/api/movies") == ["action": "search-wanted"])
    }

    @Test func decodesProviderResults() async throws {
        StubURLProtocol.route(host: host, ["GET /bazarr/api/providers/movies": .json(try load("providers_movies"))])
        let results = try await client.providers(for: .movie(radarrID: 7))
        #expect(try query("GET /bazarr/api/providers/movies")["radarrid"] == "7")
        #expect(results.count == 2)
        #expect(results[0].hi && !results[0].forced && !results[0].originalFormat)
        #expect(results[0].score == 93)
        #expect(results[0].releaseInfo == ["Dune.2021.1080p.WEB"])
        #expect(results[1].releaseInfo.isEmpty && results[1].originalFormat)
    }

    @Test func episodeProvidersUseEpisodeID() async throws {
        StubURLProtocol.route(host: host, ["GET /bazarr/api/providers/episodes": .json(try load("providers_movies"))])
        _ = try await client.providers(for: .episode(seriesID: 3, episodeID: 32))
        #expect(try query("GET /bazarr/api/providers/episodes")["episodeid"] == "32")
    }

    @Test func downloadSendsProviderFields() async throws {
        empty("POST /bazarr/api/providers/movies")
        let result = BazarrProviderResult(provider: "podnapisi", subtitle: "x9", language: "en", forced: false, hi: true, originalFormat: true)
        try await client.download(result, for: .movie(radarrID: 7))
        #expect(try form("POST /bazarr/api/providers/movies") == [
            "radarrid": "7", "provider": "podnapisi", "subtitle": "x9", "hi": "True", "forced": "False", "original_format": "True",
        ])
    }

    @Test func deleteSendsPath() async throws {
        empty("DELETE /bazarr/api/episodes/subtitles")
        let subtitle = BazarrSubtitle(name: "English", code2: "en", path: "/tv/S01E01.en.srt")
        try await client.delete(subtitle, of: .episode(seriesID: 3, episodeID: 31))
        #expect(try form("DELETE /bazarr/api/episodes/subtitles") == [
            "seriesid": "3", "episodeid": "31", "language": "en", "forced": "False", "hi": "False", "path": "/tv/S01E01.en.srt",
        ])
    }

    @Test func syncSendsTypeAndID() async throws {
        empty("PATCH /bazarr/api/subtitles")
        let subtitle = BazarrSubtitle(name: "English", code2: "en", hi: true, path: "/tv/S01E01.en.hi.srt")
        try await client.sync(subtitle, of: .episode(seriesID: 3, episodeID: 31))
        #expect(try form("PATCH /bazarr/api/subtitles") == [
            "action": "sync", "language": "en", "path": "/tv/S01E01.en.hi.srt", "type": "episode", "id": "31", "forced": "False", "hi": "True",
        ])
    }

    @Test func decodesProfiles() async throws {
        StubURLProtocol.route(host: host, ["GET /bazarr/api/system/languages/profiles": .json(try load("profiles"))])
        #expect(try await client.profiles() == [BazarrProfile(id: 2, name: "English + French"), BazarrProfile(id: 4, name: "English")])
    }

    @Test func setProfileNoneSendsNone() async throws {
        empty("POST /bazarr/api/movies")
        try await client.setProfile(nil, for: .movie(radarrID: 7))
        #expect(try form("POST /bazarr/api/movies") == ["radarrid": "7", "profileid": "none"])
    }

    @Test func episodeProfileTargetsSeries() async throws {
        empty("POST /bazarr/api/series")
        try await client.setProfile(4, for: .episode(seriesID: 3, episodeID: 31))
        #expect(try form("POST /bazarr/api/series") == ["seriesid": "3", "profileid": "4"])
    }

    @Test func wantedEpisodesPaging() async throws {
        StubURLProtocol.route(host: host, ["GET /bazarr/api/episodes/wanted": .json(try load("episodes_wanted"))])
        let page = try await client.wantedEpisodes(start: 50, length: 50)
        #expect(try query("GET /bazarr/api/episodes/wanted") == ["start": "50", "length": "50"])
        #expect(page.total == 120)
        #expect(page.items == [BazarrWantedEpisode(seriesID: 3, episodeID: 32, seriesTitle: "Show", episodeCode: "1x02", episodeTitle: "Second",
                                                   missing: [BazarrLanguage(name: "English", code2: "en")])])
    }

    @Test func wantedMoviesDecode() async throws {
        StubURLProtocol.route(host: host, ["GET /bazarr/api/movies/wanted": .json(try load("movies_wanted"))])
        let page = try await client.wantedMovies(start: 0, length: 50)
        #expect(page.items.map(\.radarrID) == [8])
        #expect(page.items.first?.missing.first?.tag == "DE HI")
    }

    @Test func statusReadsVersion() async throws {
        StubURLProtocol.route(host: host, ["GET /bazarr/api/system/status": .json(try load("status"))])
        #expect(try await client.status() == "1.5.1")
    }

    @Test func slowCallsHaveLongTimeout() {
        #expect(BazarrClient.searchEndpoint(.movie(radarrID: 7), language: french).timeout == 300)
        #expect(BazarrClient.providersEndpoint(.movie(radarrID: 7)).timeout == 300)
    }

    @Test func busyJobsCountsPendingAndRunning() async throws {
        StubURLProtocol.register(host: host) { request in
            let query = request.url?.query ?? ""
            let body = query.contains("status=pending") ? #"{"data": [{"job_id": 1, "status": "pending"}]}"#
                : query.contains("status=running") ? #"{"data": [{"job_id": 2, "status": "running"}, {"job_id": 3, "status": "running"}]}"#
                : #"{"data": []}"#
            return .response(status: 200, body: Data(body.utf8))
        }
        #expect(try await client.busyJobs() == 3)
    }

    @Test func badKeyIsUnauthorized() async {
        StubURLProtocol.route(host: host, ["GET /bazarr/api/movies": .response(status: 401, body: Data())])
        await #expect(throws: APIError.unauthorized) { try await client.movie(radarrID: 7) }
    }
}
