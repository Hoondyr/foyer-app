import Core
import Foundation
import LibraryManagerCore
import TestSupport
import Testing
@testable import SonarrCore

@Suite struct SonarrHistoryTests {
    let host = uniqueHost()
    let secrets = InMemorySecretStore()
    var instance: ServiceInstance {
        ServiceInstance(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, kindID: "sonarr", name: "Sonarr",
                        baseURL: URL(string: "https://\(host)/")!)
    }
    var http: HTTPClient { HTTPClient(session: StubURLProtocol.session()) }
    var client: SonarrClient { SonarrClient(http: http, connection: Connection(baseURL: URL(string: "https://\(host)/")!, apiKey: "k")) }
    var source: SonarrHistorySource {
        try! secrets.setSecret("k", for: instance.id.uuidString)
        return SonarrHistorySource(instance: instance, http: http, connections: StaticConnectionProvider(secrets: secrets))
    }

    func load(_ name: String) throws -> Data { try fixture(name, in: .module) }

    func query(_ key: String) -> [URLQueryItem] {
        let request = StubURLProtocol.requests(for: host).last { "\($0.httpMethod ?? "GET") \($0.url?.path ?? "")" == key }
        return request.flatMap { URLComponents(url: $0.url!, resolvingAgainstBaseURL: false)?.queryItems } ?? []
    }

    func items() async throws -> [HistoryItem] {
        StubURLProtocol.route(host: host, ["GET /api/v3/history": .json(try load("history"))])
        return try await source.history(page: 1, pageSize: 50, filter: .all).items
    }

    @Test func historyQuery() async throws {
        StubURLProtocol.route(host: host, ["GET /api/v3/history": .json(try load("history"))])
        let page = try await source.history(page: 2, pageSize: 50, filter: .failed)
        #expect(page.totalRecords == 4)
        #expect(Set(query("GET /api/v3/history")) == [
            URLQueryItem(name: "page", value: "2"), URLQueryItem(name: "pageSize", value: "50"),
            URLQueryItem(name: "sortKey", value: "date"), URLQueryItem(name: "sortDirection", value: "descending"),
            URLQueryItem(name: "includeSeries", value: "true"), URLQueryItem(name: "includeEpisode", value: "true"),
            URLQueryItem(name: "eventType", value: "4"),
        ])
    }

    @Test func allFilterSendsNoEventType() async throws {
        _ = try await items()
        #expect(!query("GET /api/v3/history").contains { $0.name == "eventType" })
    }

    @Test func itemsCarryTheSeriesPoster() throws {
        let json = #"[{"id": 1, "eventType": "downloadFolderImported", "date": "2026-12-18T10:00:00Z", "sourceTitle": "x", "seriesId": 7, "data": {}, "series": {"title": "Show", "images": [{"coverType": "poster", "url": "/MediaCover/7/poster.jpg", "remoteUrl": "https://art.example/7.jpg"}]}}]"#
        let records = try JSONDecoder.server.decode([SonarrHistoryRecord].self, from: Data(json.utf8))
        let connection = Connection(baseURL: URL(string: "https://\(host)/")!, apiKey: "k")
        let item = try #require(SonarrHistory.items(records, instance: instance, connection: connection).first)
        #expect(item.poster?.url.path.hasSuffix("poster-500.jpg") == true)
        #expect(SonarrHistory.items(records, instance: instance).first?.poster == nil)
    }

    @Test func filterInts() {
        #expect(HistoryFilter.allCases.map(SonarrHistory.eventTypes) == [[], [1], [3], [4], [5], [6], [7]])
    }

    @Test func seriesHistoryQuery() async throws {
        let records = try #require(try JSONDecoder().decode(JSONValue.self, from: try load("history"))["records"])
        StubURLProtocol.route(host: host, ["GET /api/v3/history/series": .json(try JSONEncoder().encode(records))])
        let history = try await client.history(seriesID: 7)
        #expect(history.count == 4)
        #expect(Set(query("GET /api/v3/history/series")) == [
            URLQueryItem(name: "seriesId", value: "7"),
            URLQueryItem(name: "includeSeries", value: "true"), URLQueryItem(name: "includeEpisode", value: "true"),
        ])
    }

    @Test func episodeHistoryQuery() async throws {
        StubURLProtocol.route(host: host, ["GET /api/v3/history": .json(try load("history"))])
        let history = try await client.history(episodeID: 101)
        #expect(history.count == 4)
        #expect(Set(query("GET /api/v3/history")) == [
            URLQueryItem(name: "episodeId", value: "101"),
            URLQueryItem(name: "page", value: "1"), URLQueryItem(name: "pageSize", value: "100"),
            URLQueryItem(name: "sortKey", value: "date"), URLQueryItem(name: "sortDirection", value: "descending"),
            URLQueryItem(name: "includeSeries", value: "true"), URLQueryItem(name: "includeEpisode", value: "true"),
        ])
    }

    @Test func mapsFixture() async throws {
        let items = try await items()
        #expect(items.map(\.event) == [.grabbed, .imported, .fileMissing, .unknown])
        let grab = items[0]
        #expect(grab.id == "sonarr-00000000-0000-0000-0000-000000000001-h-12")
        #expect(grab.mediaTitle == "The Expanse")
        #expect(grab.episode == "S01E05 · Home")
        #expect(grab.quality == "WEBDL-1080p")
        #expect(grab.source == "Geek")
        #expect(grab.mediaID == 7)
        #expect(items[1].source == "SAB Home")
        #expect(items[2].episode == "S01E06")
    }

    @Test func recordWithoutSeriesShowsUnknownSeries() async throws {
        let gone = try #require(try await items().last)
        #expect(gone.mediaTitle == "Unknown Series")
        #expect(gone.episode == nil)
        #expect(gone.quality == nil)
        #expect(gone.mediaID == 99)
    }

    @Test func unknownEventStillShows() async throws {
        let gone = try #require(try await items().last)
        #expect(gone.event == .unknown)
        #expect(gone.sourceTitle == "Gone.Show.S02E01")
    }

    @Test func markFailedPosts() async throws {
        let grab = try #require(try await items().first)
        StubURLProtocol.route(host: host, ["POST /api/v3/history/failed/12": .json(Data("{}".utf8))])
        try await source.markFailed(grab)
        #expect(StubURLProtocol.requests(for: host).last?.url?.path == "/api/v3/history/failed/12")
    }

    @Test func markFailedRefusesNonGrab() async throws {
        let imported = try await items()[1]
        let before = StubURLProtocol.requests(for: host).count
        await #expect(throws: APIError.notFound) { try await source.markFailed(imported) }
        #expect(StubURLProtocol.requests(for: host).count == before)
    }
}
