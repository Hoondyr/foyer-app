import Core
import Foundation
import Testing
@testable import SharedUI

/// Two servers on the same host, different ports (the user's Sonarr and Sonarr Anime).
@Suite struct TickedConnectionsTests {
    @Test func eachServerGetsItsOwnConnection() async throws {
        let secrets = InMemorySecretStore()
        let main = ServiceInstance(kindID: "sonarr", name: "Sonarr", baseURL: URL(string: "http://192.168.50.101:8989/")!)
        let anime = ServiceInstance(kindID: "sonarr", name: "Sonarr Anime", baseURL: URL(string: "http://192.168.50.101:8990/")!)
        try secrets.setSecret("main-key", for: main.id.uuidString)
        try secrets.setSecret("anime-key", for: anime.id.uuidString)
        let context = ServiceContext(http: HTTPClient(), connections: StaticConnectionProvider(secrets: secrets))
        let results = await TickedConnections.connect([main, anime], context: context)
        #expect(results.map(\.0.name) == ["Sonarr", "Sonarr Anime"])
        let ports = results.map { try? $0.1.get().baseURL.port }
        #expect(ports == [8989, 8990])
    }
}
