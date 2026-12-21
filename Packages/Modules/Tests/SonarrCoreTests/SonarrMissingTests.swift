import Core
import Foundation
import LibraryManagerCore
import TestSupport
import Testing
@testable import SonarrCore

@Suite struct SonarrMissingTests {
    let host = uniqueHost()
    var client: SonarrClient {
        SonarrClient(http: HTTPClient(session: StubURLProtocol.session()), connection: Connection(baseURL: URL(string: "https://\(host)/")!, apiKey: "k"))
    }

    func load(_ name: String) throws -> Data { try fixture(name, in: .module) }

    @Test func missingQuery() async throws {
        StubURLProtocol.route(host: host, ["GET /api/v3/wanted/missing": .json(try load("wanted-missing"))])
        _ = try await client.missing(page: 2, pageSize: 50)
        let url = try #require(StubURLProtocol.requests(for: host).last?.url)
        #expect(Set(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []) == [
            URLQueryItem(name: "page", value: "2"), URLQueryItem(name: "pageSize", value: "50"),
            URLQueryItem(name: "sortKey", value: "episodes.airDateUtc"), URLQueryItem(name: "sortDirection", value: "descending"),
            URLQueryItem(name: "includeSeries", value: "true"), URLQueryItem(name: "monitored", value: "true"),
        ])
    }

    @Test func decodesMissingPage() async throws {
        StubURLProtocol.route(host: host, ["GET /api/v3/wanted/missing": .json(try load("wanted-missing"))])
        let page = try await client.missing(page: 1, pageSize: 50)
        #expect(page.totalRecords == 24)
        let first = try #require(page.records.first)
        #expect(first.series?.title == "Brand New Show")
        #expect(episodeLabel(season: first.seasonNumber, episode: first.episodeNumber, title: first.title) == "S01E05 · Arrival")
    }

    @Test func decodesEpisodeWithoutSeries() async throws {
        StubURLProtocol.route(host: host, ["GET /api/v3/wanted/missing": .json(try load("wanted-missing"))])
        let page = try await client.missing(page: 1, pageSize: 50)
        #expect(page.records.count == 2)
        #expect(page.records[1].series == nil)
        #expect(page.records[1].seriesId == 3)
    }

    @Test func searchAllMissingBody() async throws {
        StubURLProtocol.route(host: host, ["POST /api/v3/command": .json(Data(#"{"id": 41}"#.utf8))])
        let id = try await client.searchAllMissing()
        #expect(id == 41)
        let body = try JSONDecoder().decode(JSONValue.self, from: try #require(StubURLProtocol.lastBody(host: host, "POST /api/v3/command")))
        #expect(body == .object(["name": .string("MissingEpisodeSearch"), "monitored": .bool(true)]))
    }
}

@Suite struct EpisodeMissingOrderTests {
    @Test func newerAiredFirstAndUndatedLast() {
        let old = Episode(id: 1, seriesId: 1, seasonNumber: 1, episodeNumber: 1, airDateUtc: Date(timeIntervalSince1970: 0))
        let new = Episode(id: 2, seriesId: 1, seasonNumber: 1, episodeNumber: 2, airDateUtc: Date(timeIntervalSince1970: 100))
        let undated = Episode(id: 3, seriesId: 1, seasonNumber: 1, episodeNumber: 3)
        #expect(Episode.missingOrder(new, old))
        #expect(!Episode.missingOrder(old, new))
        #expect(Episode.missingOrder(old, undated))
        #expect(!Episode.missingOrder(undated, old))
    }
}
