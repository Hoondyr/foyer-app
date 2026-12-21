import Core
import Foundation
import TestSupport
import Testing
@testable import SonarrCore

@Suite struct SonarrSourcesTests {
    let host = uniqueHost()
    let secrets = InMemorySecretStore()
    var instance: ServiceInstance {
        ServiceInstance(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, kindID: "sonarr", name: "Sonarr",
                        baseURL: URL(string: "https://\(host)/")!)
    }
    var http: HTTPClient { HTTPClient(session: StubURLProtocol.session()) }
    var connections: StaticConnectionProvider {
        try! secrets.setSecret("k", for: instance.id.uuidString)
        return StaticConnectionProvider(secrets: secrets)
    }
    var range: DateInterval {
        DateInterval(start: try! Date("2026-12-01T00:00:00Z", strategy: .iso8601), duration: 30 * 86_400)
    }

    func load(_ name: String) throws -> Data { try fixture(name, in: .module) }

    @Test func mapsEpisodeToEvent() async throws {
        StubURLProtocol.route(host: host, ["GET /api/v3/calendar": .json(try load("calendar"))])
        let source = SonarrCalendarSource(instance: instance, http: http, connections: connections)
        let events = try await source.events(in: range)
        let event = try #require(events.first)
        #expect(event.id == "sonarr-00000000-0000-0000-0000-000000000001-ep-21")
        #expect(event.title == "Brand New Show")
        #expect(event.subtitle == "S01E05 · Arrival")
        #expect(event.date == (try Date("2026-12-10T02:00:00Z", strategy: .iso8601)))
        #expect(event.hasFile == false)
        #expect(event.poster?.url.absoluteString == "https://\(host)/api/v3/mediacover/2/poster-500.jpg")
        #expect(event.instanceID == instance.id)
        #expect(event.kindID == "sonarr")
        #expect(event.mediaID == 2)
    }

    @Test func skipsEpisodesWithoutAirDate() async throws {
        let body = #"[{"id": 1, "seriesId": 1, "seasonNumber": 1, "episodeNumber": 1, "hasFile": false, "monitored": true}]"#
        StubURLProtocol.route(host: host, ["GET /api/v3/calendar": .json(Data(body.utf8))])
        let events = try await SonarrCalendarSource(instance: instance, http: http, connections: connections).events(in: range)
        #expect(events.isEmpty)
    }

    @Test func sonarrQueueItemTitleAndProgress() async throws {
        StubURLProtocol.route(host: host, ["GET /api/v3/queue": .json(try load("queue"))])
        let items = try await SonarrActivitySource(instance: instance, http: http, connections: connections).items()
        let first = try #require(items.first)
        #expect(first.title == "The Expanse")
        #expect(first.subtitle == "S01E02 · The Big Empty")
        #expect(first.progress == 0.75)
        #expect(first.status == .downloading)
        #expect(first.timeLeft == .seconds(754))
        #expect(first.sizeBytes == 100)
        #expect(first.downloadID == "SABnzbd_nzo_abc")
        #expect(!first.needsImportAction)
        let second = items[1]
        #expect(second.title == "Unknown.Release")
        #expect(second.status == .warning)
        #expect(second.message == "No files found are eligible for import")
        #expect(second.downloadID == "QB123")
        #expect(second.needsImportAction)
    }

    @Test func removeCallsDeleteWithBlocklist() async throws {
        StubURLProtocol.route(host: host, [
            "GET /api/v3/queue": .json(try load("queue")),
            "DELETE /api/v3/queue/31": .json(Data()),
        ])
        let source = SonarrActivitySource(instance: instance, http: http, connections: connections)
        let item = try #require(try await source.items().first)
        try await source.remove(itemID: item.id, blocklist: true)
        let request = try #require(StubURLProtocol.requests(for: host).last)
        #expect(request.httpMethod == "DELETE")
        #expect(request.url?.path == "/api/v3/queue/31")
        #expect(request.url?.query == "removeFromClient=true&blocklist=true")
    }

    @Test func missingKeySurfacesError() async {
        let source = SonarrCalendarSource(instance: instance, http: http, connections: StaticConnectionProvider(secrets: InMemorySecretStore()))
        await #expect(throws: APIError.missingAPIKey) { try await source.events(in: range) }
    }
}
