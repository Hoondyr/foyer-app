import Core
import Foundation
import SwiftUI
import Testing
@testable import SharedUI

@MainActor
private struct FakeModule: ServiceModule {
    let kind: ServiceKind

    func librarySection(for instances: [ServiceInstance], context: ServiceContext) -> LibrarySection? { nil }
    func calendarSource(for instance: ServiceInstance, context: ServiceContext) -> (any CalendarSource)? { nil }
    func activitySource(for instance: ServiceInstance, context: ServiceContext) -> (any ActivitySource)? { nil }
    func testConnection(baseURL: URL, apiKey: String, context: ServiceContext) async throws(APIError) -> String { "1.0" }

    func homeActions(for instances: [ServiceInstance], context: ServiceContext) -> [HomeAction] {
        [HomeAction(id: "\(kind.id).act", title: kind.displayName, systemImage: "circle", route: HomeRoute(card: "\(kind.id).card", screen: "s"))]
    }
}

private struct NoConnections: ConnectionProvider {
    func connection(for instance: ServiceInstance) async throws(APIError) -> Connection { throw .timedOut }
}

@MainActor
@Suite struct ServiceRegistryTests {
    let sonarr = ServiceKind(id: "sonarr", displayName: "Sonarr", systemImage: "tv", defaultPort: 8989)
    let radarr = ServiceKind(id: "radarr", displayName: "Radarr", systemImage: "film", defaultPort: 7878)

    @Test func homeActionsNeedAServer() {
        let registry = ServiceRegistry(modules: [FakeModule(kind: sonarr), FakeModule(kind: radarr)])
        let context = ServiceContext(http: HTTPClient(), connections: NoConnections())
        let radarrServer = ServiceInstance(kindID: "radarr", name: "R", baseURL: URL(string: "http://r.test")!)
        let sonarrServer = ServiceInstance(kindID: "sonarr", name: "S", baseURL: URL(string: "http://s.test")!)
        #expect(registry.homeActions(instances: [radarrServer], context: context).map(\.id) == ["radarr.act"])
        #expect(registry.homeActions(instances: [radarrServer, sonarrServer], context: context).map(\.id) == ["sonarr.act", "radarr.act"])
        #expect(registry.homeActions(instances: [], context: context).isEmpty)
    }

    @Test func looksUpByKindID() {
        let registry = ServiceRegistry(modules: [FakeModule(kind: sonarr), FakeModule(kind: radarr)])
        #expect(registry.module(for: "radarr")?.kind == radarr)
        #expect(registry.module(for: "missing") == nil)
    }

    @Test func kindsKeepRegistrationOrder() {
        let registry = ServiceRegistry(modules: [FakeModule(kind: radarr), FakeModule(kind: sonarr)])
        #expect(registry.kinds == [radarr, sonarr])
    }

    @Test func homeCardsDefaultToNone() {
        let registry = ServiceRegistry(modules: [FakeModule(kind: sonarr)])
        let instance = ServiceInstance(kindID: "sonarr", name: "Sonarr", baseURL: URL(string: "http://s")!)
        #expect(registry.homeCards(instances: [instance], context: ServiceContext(http: HTTPClient(), connections: NoConnections())).isEmpty)
    }
}
