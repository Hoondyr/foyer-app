import Core
import Foundation
import TestSupport
import Testing
@testable import SeerrCore

@Suite struct SeerrClientTests {
    let host = uniqueHost()
    var client: SeerrClient {
        SeerrClient(
            http: HTTPClient(session: StubURLProtocol.session()),
            connection: Connection(baseURL: URL(string: "https://\(host)/seerr/")!, apiKey: "k")
        )
    }

    func load(_ name: String) throws -> Data { try fixture(name, in: .module) }

    func body(_ key: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: try #require(StubURLProtocol.lastBody(host: host, key)))
    }

    func values(_ name: String) -> [String] {
        let url = StubURLProtocol.requests(for: host).last?.url
        let items = url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? []
        return items.filter { $0.name == name }.compactMap(\.value)
    }

    @Test func requestsDecodeLeniently() async throws {
        StubURLProtocol.route(host: host, ["GET /seerr/api/v1/request": .json(try load("requests"))])
        let page = try await client.requests(filter: .pending, sort: .added, skip: 0, take: 20)
        #expect(page.results.map(\.id) == [12, 11, 10])
        #expect(page.pages == 3)
        #expect(page.total == 45)
        #expect(page.results[0].status == .pending)
        #expect(page.results[0].requestedBy?.displayName == "Alex")
        #expect(page.results[0].modifiedBy == nil)
        #expect(page.results[0].tmdbID == 945961)
        #expect(page.results[1].status == .unknown)
        #expect(page.results[1].is4k)
        #expect(page.results[1].requestedBy?.displayName == "owner")
        #expect(page.results[2].type == .tv)
        #expect(page.results[2].seasons == [1, 2])
        #expect(page.results[2].media?.externalServiceId == 17)
        #expect(page.results[2].media?.seasons.first?.status == .available)
        #expect(StubURLProtocol.requests(for: host).last?.value(forHTTPHeaderField: "X-Api-Key") == "k")
    }

    @Test func requestsSendFilterAndPaging() async throws {
        StubURLProtocol.route(host: host, ["GET /seerr/api/v1/request": .json(try load("requests"))])
        _ = try await client.requests(filter: .pending, sort: .added, skip: 20, take: 20)
        #expect(values("filter") == ["pending"])
        #expect(values("sort") == ["added"])
        #expect(values("skip") == ["20"])
        #expect(values("take") == ["20"])
        _ = try await client.requests(filter: .all, sort: .modified, skip: 0, take: 3)
        #expect(values("filter") == ["all"])
        #expect(values("sort") == ["modified"])
    }

    @Test func countDecodes() async throws {
        StubURLProtocol.route(host: host, ["GET /seerr/api/v1/request/count": .json(try load("request-count"))])
        let count = try await client.requestCount()
        #expect(count.pending == 4)
        #expect(count.declined == 2)
    }

    @Test func approveAndDeclinePostToStatusPath() async throws {
        StubURLProtocol.route(host: host, [
            "POST /seerr/api/v1/request/12/approve": .json(try load("approved")),
            "POST /seerr/api/v1/request/12/decline": .json(try load("approved")),
            "POST /seerr/api/v1/request/12/retry": .json(try load("approved")),
            "DELETE /seerr/api/v1/request/12": .response(status: 204, body: Data()),
        ])
        #expect(try await client.approve(12).status == .approved)
        _ = try await client.decline(12)
        _ = try await client.retry(12)
        try await client.deleteRequest(12)
        let sent = StubURLProtocol.requests(for: host).map { "\($0.httpMethod ?? "") \($0.url?.path ?? "")" }
        #expect(sent == [
            "POST /seerr/api/v1/request/12/approve", "POST /seerr/api/v1/request/12/decline",
            "POST /seerr/api/v1/request/12/retry", "DELETE /seerr/api/v1/request/12",
        ])
    }

    @Test func trendingSendsMediaTypeAndDropsPeople() async throws {
        StubURLProtocol.route(host: host, ["GET /seerr/api/v1/discover/trending": .json(try load("trending"))])
        let page = try await client.trending(page: 2, type: .tv)
        #expect(values("mediaType") == ["tv"])
        #expect(values("page") == ["2"])
        #expect(page.results.map(\.name) == ["Dune: Part Three", "Severance"])
        #expect(page.results[0].id == SeerrTitleID(type: .movie, tmdbId: 945961))
        #expect(page.results[0].year == 2026)
        #expect(page.results[0].mediaInfo?.status == .available)
        #expect(page.results[1].id.type == .tv)
        #expect(page.results[1].mediaInfo == nil)
        #expect(page.hasMore)
        _ = try await client.trending(page: 1, type: nil)
        #expect(values("mediaType") == ["all"])
    }

    @Test func searchDropsPeople() async throws {
        StubURLProtocol.route(host: host, ["GET /seerr/api/v1/search": .json(try load("search"))])
        let page = try await client.search("dune", page: 1)
        #expect(values("query") == ["dune"])
        #expect(page.results.map(\.name) == ["Dune"])
        #expect(!page.hasMore)
    }

    @Test func movieAndTVDecodeIntoTitle() async throws {
        StubURLProtocol.route(host: host, [
            "GET /seerr/api/v1/movie/945961": .json(try load("movie")),
            "GET /seerr/api/v1/tv/95396": .json(try load("tv")),
        ])
        let movie = try await client.title(SeerrTitleID(type: .movie, tmdbId: 945961))
        #expect(movie.id == SeerrTitleID(type: .movie, tmdbId: 945961))
        #expect(movie.name == "Dune: Part Three")
        #expect(movie.runtime == 166)
        #expect(movie.genres == ["Science Fiction", "Adventure"])
        #expect(movie.mediaInfo?.requests.map(\.id) == [12])
        let show = try await client.title(SeerrTitleID(type: .tv, tmdbId: 95396))
        #expect(show.id.type == .tv)
        #expect(show.year == 2022)
        #expect(show.seasons.map(\.seasonNumber) == [0, 1, 2, 3])
        #expect(show.tvdbId == 371980)
        #expect(show.backdropPath == nil)
        #expect(show.mediaInfo?.requests.first?.seasons == [2])
    }

    @Test func titleDetailsDecode() async throws {
        StubURLProtocol.route(host: host, [
            "GET /seerr/api/v1/movie/945961": .json(try load("movie")),
            "GET /seerr/api/v1/tv/95396": .json(try load("tv")),
        ])
        let movie = try await client.title(SeerrTitleID(type: .movie, tmdbId: 945961)).details
        #expect(movie.tagline == "The end of the war.")
        #expect(movie.status == "Released")
        #expect(movie.releaseDate == "2026-12-18")
        #expect(movie.voteAverage == 8.1)
        #expect(movie.budget == 190000000)
        #expect(movie.revenue == nil)
        #expect(movie.makers == ["Denis Villeneuve"])
        #expect(movie.companies == ["Legendary", "Villeneuve Films"])
        #expect(movie.cast.map(\.name) == ["Timothée Chalamet", "Zendaya"])
        #expect(movie.cast.first?.profilePath == "/tc.jpg")
        #expect(movie.trailer == URL(string: "https://www.youtube.com/watch?v=trailer"))
        let show = try await client.title(SeerrTitleID(type: .tv, tmdbId: 95396)).details
        #expect(show.releaseDate == "2022-02-17")
        #expect(show.lastAirDate == "2026-03-20")
        #expect(show.voteAverage == nil)
        #expect(show.numberOfEpisodes == 29)
        #expect(show.nextEpisode?.seasonNumber == 4)
        #expect(show.nextEpisode?.airDate == "2027-01-16")
        #expect(show.makers == ["Dan Erickson"])
        #expect(show.companies == ["Apple TV+"])
        #expect(show.trailer == nil)
    }

    @Test func ratingsDecodeForMoviesOnly() async throws {
        StubURLProtocol.route(host: host, ["GET /seerr/api/v1/movie/945961/ratingscombined": .json(try load("ratings"))])
        let scores = try await client.ratings(SeerrTitleID(type: .movie, tmdbId: 945961))
        #expect(scores == SeerrRatings(criticsScore: 92, criticsRating: "Certified Fresh", audienceScore: 89, imdbScore: 8.4))
        let show = try await client.ratings(SeerrTitleID(type: .tv, tmdbId: 95396))
        #expect(show.isEmpty)
    }

    @Test func newMovieRequestBodyHasNoEmptyKeys() async throws {
        StubURLProtocol.route(host: host, ["POST /seerr/api/v1/request": .json(try load("approved"), status: 201)])
        _ = try await client.request(SeerrNewRequest(type: .movie, tmdbId: 945961))
        let sent = try body("POST /seerr/api/v1/request")
        #expect(sent == .object(["mediaType": .string("movie"), "mediaId": .number(945961), "is4k": .bool(false)]))
    }

    @Test func newTVRequestBodySendsSeasonsAndOverrides() async throws {
        StubURLProtocol.route(host: host, ["POST /seerr/api/v1/request": .json(try load("approved"), status: 201)])
        _ = try await client.request(SeerrNewRequest(type: .tv, tmdbId: 95396, tvdbId: 371980, seasons: [2, 3], is4k: true, serverId: 1, profileId: 6, rootFolder: "/kids"))
        let sent = try body("POST /seerr/api/v1/request")
        #expect(sent["seasons"] == .array([.number(2), .number(3)]))
        #expect(sent["tvdbId"] == .number(371980))
        #expect(sent["is4k"] == .bool(true))
        #expect(sent["serverId"] == .number(1))
        #expect(sent["profileId"] == .number(6))
        #expect(sent["rootFolder"] == .string("/kids"))
        #expect(sent["languageProfileId"] == nil)
    }

    @Test func errorMessageSurfaces() async throws {
        let reply = Data(#"{"message":"Request for this media already exists."}"#.utf8)
        StubURLProtocol.route(host: host, ["POST /seerr/api/v1/request": .json(reply, status: 409)])
        do {
            _ = try await client.request(SeerrNewRequest(type: .movie, tmdbId: 1))
            Issue.record("expected an error")
        } catch {
            #expect((error as? APIError)?.userMessage == "Request for this media already exists.")
        }
    }

    @Test func arrServersAndOptionsDecode() async throws {
        StubURLProtocol.route(host: host, [
            "GET /seerr/api/v1/service/radarr": .json(try load("service-radarr")),
            "GET /seerr/api/v1/service/radarr/0": .json(try load("service-radarr-0")),
            "GET /seerr/api/v1/settings/radarr": .json(try load("settings-radarr")),
        ])
        let servers = try await client.arrServers(.movie)
        #expect(servers.map(\.name) == ["Radarr", "Radarr 4K"])
        #expect(servers[1].is4k)
        #expect(servers[0].activeProfileId == 4)
        let options = try await client.arrOptions(.movie, serverID: 0)
        #expect(options.profiles.map(\.name) == ["HD-1080p", "Ultra-HD"])
        #expect(options.rootFolders == ["/movies", "/kids"])
        #expect(options.languageProfiles.isEmpty)
        let addresses = try await client.arrAddresses(.movie)
        #expect(addresses.first?.hostname == "Radarr.Local")
        #expect(addresses.first?.baseUrl == "/radarr")
    }

    @Test func statusAndImageCaching() async throws {
        StubURLProtocol.route(host: host, [
            "GET /seerr/api/v1/status": .json(try load("status")),
            "GET /seerr/api/v1/settings/public": .json(try load("public-settings")),
        ])
        let status = try await client.status(checkUpdate: true)
        #expect(status == SeerrServerStatus(version: "3.5.2", updateAvailable: true))
        #expect(values("checkUpdateAvailable") == ["true"])
        #expect(try await client.cachesImages() == false)
    }
}

@Suite struct SeerrImagesTests {
    @Test func profilePhotoUsesItsOwnSize() throws {
        let source = try #require(SeerrImages.profile("/tc.jpg", base: URL(string: "https://s.test/")!))
        #expect(source.url.absoluteString == "https://s.test/imageproxy/tmdb/t/p/w185/tc.jpg")
        #expect(source.fallbacks.first?.url.absoluteString == "https://image.tmdb.org/t/p/w185/tc.jpg")
    }

    @Test func tmdbDaysAreUTCMidnight() {
        #expect(SeerrTitleDetails.day("2026-12-18") == Date(timeIntervalSince1970: 1_797_552_000))
        #expect(SeerrTitleDetails.day("") == nil)
        #expect(SeerrTitleDetails.day("soon") == nil)
    }

    @Test func posterGoesThroughProxy() {
        let base = URL(string: "https://h.test/seerr/")!
        #expect(SeerrImages.poster("/abc.jpg", base: base)?.url.absoluteString == "https://h.test/seerr/imageproxy/tmdb/t/p/w300_and_h450_face/abc.jpg")
        #expect(SeerrImages.poster("/abc.jpg", base: base)?.headers.isEmpty == true)
        #expect(SeerrImages.poster("/abc.jpg", base: URL(string: "https://h.test")!)?.url.absoluteString == "https://h.test/imageproxy/tmdb/t/p/w300_and_h450_face/abc.jpg")
        #expect(SeerrImages.backdrop("/b.jpg", base: base)?.url.absoluteString == "https://h.test/seerr/imageproxy/tmdb/t/p/w1920_and_h800_multi_faces/b.jpg")
        #expect(SeerrImages.poster("/abc.jpg", base: base)?.fallbacks.map(\.url.absoluteString) == ["https://image.tmdb.org/t/p/w300_and_h450_face/abc.jpg"])
        #expect(SeerrImages.poster(nil, base: base) == nil)
        #expect(SeerrImages.poster("", base: base) == nil)
    }
}
