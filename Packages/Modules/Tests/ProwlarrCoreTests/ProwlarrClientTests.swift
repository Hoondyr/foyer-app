import Core
import Foundation
import LibraryManagerCore
import TestSupport
import Testing
@testable import ProwlarrCore

@Suite struct ProwlarrClientTests {
    let host = uniqueHost()
    var client: ProwlarrClient {
        ProwlarrClient(
            http: HTTPClient(session: StubURLProtocol.session()),
            connection: Connection(baseURL: URL(string: "https://\(host)/prowlarr/")!, apiKey: "k")
        )
    }

    func load(_ name: String) throws -> Data { try fixture(name, in: .module) }

    func body(_ key: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: try #require(StubURLProtocol.lastBody(host: host, key)))
    }

    /// Every query item of the last request, repeated keys kept.
    func queryItems() -> [URLQueryItem] {
        let url = StubURLProtocol.requests(for: host).last?.url
        return url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? []
    }

    func values(_ name: String) -> [String] { queryItems().filter { $0.name == name }.compactMap(\.value) }

    @Test func indexersDecodeLeniently() async throws {
        StubURLProtocol.route(host: host, ["GET /prowlarr/api/v1/indexer": .json(try load("indexer"))])
        let indexers = try await client.indexers()
        #expect(indexers.map(\.name) == ["1337x", "NZBgeek"])
        #expect(indexers[0].protocol == .torrent)
        #expect(indexers[0].privacy == .public)
        #expect(indexers[0].categories.map(\.id) == [2000, 5000])
        #expect(indexers[1].protocol == .usenet)
        #expect(indexers[1].privacy == .unknown)
        #expect(indexers[1].priority == 10)
        #expect(indexers[1].status == nil)
    }

    @Test func statusesDecode() async throws {
        StubURLProtocol.route(host: host, ["GET /prowlarr/api/v1/indexerstatus": .json(try load("indexerstatus"))])
        let statuses = try await client.indexerStatuses()
        #expect(statuses.map(\.indexerId) == [7])
        #expect(statuses[0].disabledTill == ISO8601DateFormatter().date(from: "2026-12-19T21:40:00Z"))
    }

    @Test func indexersWithStatusJoins() async throws {
        StubURLProtocol.route(host: host, [
            "GET /prowlarr/api/v1/indexer": .json(try load("indexer")),
            "GET /prowlarr/api/v1/indexerstatus": .json(try load("indexerstatus")),
        ])
        let indexers = try await client.indexersWithStatus()
        #expect(indexers[0].status == nil)
        #expect(indexers[1].status?.indexerId == 7)
    }

    @Test func indexersWithStatusSurvivesStatusFailure() async throws {
        StubURLProtocol.route(host: host, [
            "GET /prowlarr/api/v1/indexer": .json(try load("indexer")),
            "GET /prowlarr/api/v1/indexerstatus": .json(Data("{}".utf8), status: 500),
        ])
        #expect(try await client.indexersWithStatus().count == 2)
    }

    @Test func setEnabledKeepsUnknownFields() async throws {
        StubURLProtocol.route(host: host, [
            "GET /prowlarr/api/v1/indexer/7": .json(try load("indexer-7")),
            "PUT /prowlarr/api/v1/indexer/7": .json(try load("indexer-7")),
        ])
        try await client.setIndexerEnabled(id: 7, false)
        let sent = try body("PUT /prowlarr/api/v1/indexer/7")
        #expect(sent["enable"] == .bool(false))
        #expect(sent["redirect"] == .bool(false))
        #expect(sent["fields"]?[0]?["value"] == .string("secret"))
        #expect(sent["configContract"] == .string("NewznabSettings"))
    }

    @Test func testSendsFetchedResource() async throws {
        StubURLProtocol.route(host: host, [
            "GET /prowlarr/api/v1/indexer/7": .json(try load("indexer-7")),
            "POST /prowlarr/api/v1/indexer/test": .json(Data()),
        ])
        try await client.testIndexer(id: 7)
        let fetched = try JSONDecoder().decode(JSONValue.self, from: try load("indexer-7"))
        #expect(try body("POST /prowlarr/api/v1/indexer/test") == fetched)
    }

    @Test func testFailureCarriesServerReason() async throws {
        StubURLProtocol.route(host: host, [
            "GET /prowlarr/api/v1/indexer/7": .json(try load("indexer-7")),
            "POST /prowlarr/api/v1/indexer/test": .json(Data(#"[{"propertyName":"","errorMessage":"Invalid API key"}]"#.utf8), status: 400),
        ])
        await #expect(throws: APIError.server(status: 400, message: "Invalid API key")) { try await client.testIndexer(id: 7) }
    }

    @Test func testAllReadsFailuresFrom400() async throws {
        StubURLProtocol.route(host: host, ["POST /prowlarr/api/v1/indexer/testall": .json(try load("testall"), status: 400)])
        let results = try await client.testAllIndexers()
        #expect(results.count == 2)
        #expect(results[0] == IndexerTestResult(id: 4, isValid: true))
        #expect(results[1] == IndexerTestResult(id: 7, isValid: false, failures: ["Unable to connect to indexer"]))
    }

    @Test func deleteSendsDelete() async throws {
        StubURLProtocol.route(host: host, ["DELETE /prowlarr/api/v1/indexer/7": .json(Data())])
        try await client.deleteIndexer(id: 7)
        #expect(StubURLProtocol.requests(for: host).last?.httpMethod == "DELETE")
    }

    @Test func searchSendsRepeatedKeys() async throws {
        StubURLProtocol.route(host: host, ["GET /prowlarr/api/v1/search": .json(try load("search"))])
        let results = try await client.search(query: "dune", categories: [2000, 5000], indexerIDs: [4])
        #expect(values("query") == ["dune"])
        #expect(values("type") == ["search"])
        #expect(values("categories") == ["2000", "5000"])
        #expect(values("indexerIds") == ["4"])
        #expect(results.count == 2)
        #expect(results[0].id == "4_https://1337x.to/torrent/1")
        #expect(results[0].seeders == 812)
        #expect(results[0].size == 21_474_836_480)
        #expect(results[0].categoryIDs == [2000])
        #expect(results[0].infoUrl == URL(string: "https://1337x.to/torrent/1/"))
        #expect(results[1].protocol == .usenet)
        #expect(results[1].seeders == nil)
        #expect(results[1].infoUrl == nil)
    }

    @Test func searchAllIndexersSendsNoIDs() async throws {
        StubURLProtocol.route(host: host, ["GET /prowlarr/api/v1/search": .json(Data("[]".utf8))])
        _ = try await client.search(query: "dune", categories: [], indexerIDs: [])
        #expect(values("indexerIds").isEmpty)
        #expect(values("categories").isEmpty)
    }

    @Test func grabSendsGuidAndIndexer() async throws {
        StubURLProtocol.route(host: host, ["POST /prowlarr/api/v1/search": .json(Data("{}".utf8))])
        try await client.grab(ProwlarrRelease(guid: "nzb-55", indexerId: 7, indexer: "NZBgeek", title: "Dune"))
        #expect(try body("POST /prowlarr/api/v1/search") == .object(["guid": .string("nzb-55"), "indexerId": .number(7)]))
    }

    @Test func historySendsEventFilter() async throws {
        StubURLProtocol.route(host: host, ["GET /prowlarr/api/v1/history": .json(try load("history"))])
        let page = try await client.history(page: 2, pageSize: 50, event: .releaseGrabbed)
        #expect(values("eventType") == ["1"])
        #expect(values("page") == ["2"])
        #expect(values("sortKey") == ["date"])
        #expect(values("sortDirection") == ["descending"])
        #expect(page.totalRecords == 3)
        #expect(page.records.map(\.eventType) == [.releaseGrabbed, .indexerQuery, .unknown])
        #expect(page.records[0].title == "Dune Part Two 2024 2160p")
        #expect(page.records[0].sourceApp == "Radarr")
        #expect(page.records[1].title == "Dune Part Two")
        #expect(page.records[1].successful == false)
        #expect(page.records[1].results == nil)
        #expect(page.records[1].elapsedMS == 1500)
        #expect(page.records[2].title == "Unknown")
        #expect(page.records[2].sourceApp == nil)

        _ = try await client.history(page: 1, pageSize: 50, event: nil)
        #expect(values("eventType").isEmpty)
    }

    @Test func indexerHistoryAsksForOneIndexer() async throws {
        StubURLProtocol.route(host: host, ["GET /prowlarr/api/v1/history/indexer": .json(Data("[]".utf8))])
        _ = try await client.indexerHistory(indexerID: 7, limit: 20)
        #expect(values("indexerId") == ["7"])
        #expect(values("limit") == ["20"])
    }

    @Test func statsDecodeAndSort() async throws {
        StubURLProtocol.route(host: host, ["GET /prowlarr/api/v1/indexerstats": .json(try load("indexerstats"))])
        let stats = try await client.stats()
        #expect(stats.rows.map(\.indexerName) == ["NZBgeek", "1337x"])
        #expect(stats.indexers.first { $0.indexerId == 4 }?.failures == 6)
        #expect(stats.indexers.first { $0.indexerId == 7 }?.numberOfFailedGrabs == 0)
        #expect(stats.userAgents == [UsageStatistic(name: "Sonarr", queries: 300, grabs: 20)])
        #expect(stats.hosts.last == UsageStatistic(name: "Unknown", queries: 1, grabs: 0))
    }

    @Test func applicationsDecode() async throws {
        StubURLProtocol.route(host: host, ["GET /prowlarr/api/v1/applications": .json(try load("applications"))])
        let apps = try await client.applications()
        #expect(apps.map(\.name) == ["Sonarr", "Radarr 4K"])
        #expect(apps.map(\.syncLevel) == [.fullSync, .unknown])
    }

    @Test func syncStartsCommand() async throws {
        StubURLProtocol.route(host: host, ["POST /prowlarr/api/v1/command": .json(try load("command"))])
        #expect(try await client.syncAppIndexers() == 88)
        #expect(try body("POST /prowlarr/api/v1/command") == .object(["name": .string("ApplicationIndexerSync")]))
    }

    @Test func statusUsesV1() async throws {
        StubURLProtocol.route(host: host, ["GET /prowlarr/api/v1/system/status": .json(try load("system-status"))])
        #expect(try await client.status().version == "2.0.5.5160")
    }
}
