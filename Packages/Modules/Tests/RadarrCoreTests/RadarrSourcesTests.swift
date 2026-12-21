import Core
import Foundation
import TestSupport
import Testing
@testable import RadarrCore

@Suite struct RadarrSourcesTests {
    let host = uniqueHost()
    let secrets = InMemorySecretStore()
    var instance: ServiceInstance {
        ServiceInstance(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, kindID: "radarr", name: "Radarr",
                        baseURL: URL(string: "https://\(host)/")!)
    }
    var http: HTTPClient { HTTPClient(session: StubURLProtocol.session()) }
    var connections: StaticConnectionProvider {
        try! secrets.setSecret("k", for: instance.id.uuidString)
        return StaticConnectionProvider(secrets: secrets)
    }

    func load(_ name: String) throws -> Data { try fixture(name, in: .module) }

    @Test func emitsEventPerReleaseDateInRange() async throws {
        StubURLProtocol.route(host: host, ["GET /api/v3/calendar": .json(try load("calendar"))])
        let range = DateInterval(start: try Date("2026-12-01T00:00:00Z", strategy: .iso8601), duration: 31 * 86_400)
        let events = try await RadarrCalendarSource(instance: instance, http: http, connections: connections).events(in: range)
        #expect(events.map(\.subtitle) == ["In Cinemas", "Digital Release"])
        #expect(events.map(\.title) == ["Soon", "Soon"])
        #expect(events.map(\.mediaID) == [9, 9])
        #expect(Set(events.map(\.id)).count == 2)
    }

    @Test func radarrQueueItem() async throws {
        StubURLProtocol.route(host: host, ["GET /api/v3/queue": .json(try load("queue"))])
        let item = try #require(try await RadarrActivitySource(instance: instance, http: http, connections: connections).items().first)
        #expect(item.title == "Soon")
        #expect(item.subtitle == "2026")
        #expect(item.progress == 0.75)
        #expect(item.timeLeft == .seconds(3_600))
        #expect(item.downloadID == "QB999")
        #expect(!item.needsImportAction)
    }

    @Test func removeCallsDelete() async throws {
        StubURLProtocol.route(host: host, [
            "GET /api/v3/queue": .json(try load("queue")),
            "DELETE /api/v3/queue/41": .json(Data()),
        ])
        let source = RadarrActivitySource(instance: instance, http: http, connections: connections)
        let item = try #require(try await source.items().first)
        try await source.remove(itemID: item.id, blocklist: false)
        #expect(StubURLProtocol.requests(for: host).last?.url?.query == "removeFromClient=true&blocklist=false")
    }
}
