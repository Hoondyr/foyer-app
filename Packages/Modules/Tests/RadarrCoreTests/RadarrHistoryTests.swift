import Core
import Foundation
import LibraryManagerCore
import TestSupport
import Testing
@testable import RadarrCore

@Suite struct RadarrHistoryTests {
    let host = uniqueHost()
    let secrets = InMemorySecretStore()
    var instance: ServiceInstance {
        ServiceInstance(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, kindID: "radarr", name: "Radarr",
                        baseURL: URL(string: "https://\(host)/")!)
    }
    var http: HTTPClient { HTTPClient(session: StubURLProtocol.session()) }
    var client: RadarrClient { RadarrClient(http: http, connection: Connection(baseURL: URL(string: "https://\(host)/")!, apiKey: "k")) }
    var source: RadarrHistorySource {
        try! secrets.setSecret("k", for: instance.id.uuidString)
        return RadarrHistorySource(instance: instance, http: http, connections: StaticConnectionProvider(secrets: secrets))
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

    @Test func itemsCarryTheMoviePoster() throws {
        let json = #"[{"id": 1, "eventType": "downloadFolderImported", "date": "2026-12-18T10:00:00Z", "sourceTitle": "x", "movieId": 5, "data": {}, "movie": {"title": "Dune", "year": 2021, "images": [{"coverType": "poster", "url": "/MediaCover/5/poster.jpg", "remoteUrl": "https://art.example/5.jpg"}]}}]"#
        let records = try JSONDecoder.server.decode([RadarrHistoryRecord].self, from: Data(json.utf8))
        let connection = Connection(baseURL: URL(string: "https://\(host)/")!, apiKey: "k")
        let item = try #require(RadarrHistory.items(records, instance: instance, connection: connection).first)
        #expect(item.poster?.url.path.hasSuffix("poster-500.jpg") == true)
        #expect(RadarrHistory.items(records, instance: instance).first?.poster == nil)
    }

    @Test func historyQuery() async throws {
        StubURLProtocol.route(host: host, ["GET /api/v3/history": .json(try load("history"))])
        _ = try await source.history(page: 3, pageSize: 50, filter: .renamed)
        #expect(Set(query("GET /api/v3/history")) == [
            URLQueryItem(name: "page", value: "3"), URLQueryItem(name: "pageSize", value: "50"),
            URLQueryItem(name: "sortKey", value: "date"), URLQueryItem(name: "sortDirection", value: "descending"),
            URLQueryItem(name: "includeMovie", value: "true"), URLQueryItem(name: "eventType", value: "8"),
        ])
    }

    @Test func filterInts() {
        #expect(HistoryFilter.allCases.map(RadarrHistory.eventTypes) == [[], [1], [3], [4], [6], [8], [9]])
    }

    @Test func movieHistoryQuery() async throws {
        let records = try #require(try JSONDecoder().decode(JSONValue.self, from: try load("history"))["records"])
        StubURLProtocol.route(host: host, ["GET /api/v3/history/movie": .json(try JSONEncoder().encode(records))])
        let history = try await client.history(movieID: 5)
        #expect(history.count == 3)
        #expect(Set(query("GET /api/v3/history/movie")) == [
            URLQueryItem(name: "movieId", value: "5"), URLQueryItem(name: "includeMovie", value: "true"),
        ])
    }

    @Test func mapsFixture() async throws {
        let items = try await items()
        #expect(items.map(\.event) == [.grabbed, .fileRenamed, .downloadFailed])
        let grab = items[0]
        #expect(grab.id == "radarr-00000000-0000-0000-0000-000000000002-h-30")
        #expect(grab.mediaTitle == "Dune (2021)")
        #expect(grab.episode == nil)
        #expect(grab.quality == "Bluray-2160p")
        #expect(grab.source == "Tracker")
        #expect(grab.mediaID == 5)
        #expect(items[2].mediaTitle == "Unknown Movie")
        #expect(items[2].source == "SABnzbd")
        #expect(items[2].mediaID == 7)
    }

    @Test func movieWithoutYear() async throws {
        #expect(try await items()[1].mediaTitle == "Untitled Project")
    }

    @Test func markFailedPosts() async throws {
        let grab = try #require(try await items().first)
        StubURLProtocol.route(host: host, ["POST /api/v3/history/failed/30": .json(Data("{}".utf8))])
        try await source.markFailed(grab)
        #expect(StubURLProtocol.requests(for: host).last?.url?.path == "/api/v3/history/failed/30")
    }

    @Test func markFailedRefusesNonGrab() async throws {
        let failed = try await items()[2]
        let before = StubURLProtocol.requests(for: host).count
        await #expect(throws: APIError.notFound) { try await source.markFailed(failed) }
        #expect(StubURLProtocol.requests(for: host).count == before)
    }
}
