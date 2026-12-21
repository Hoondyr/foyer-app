import Core
import Foundation
import SwiftUI
import Testing
@testable import SharedUI

private struct NoStatus: ServiceStatusSource {
    func versionInfo() async throws(APIError) -> ServerVersionInfo { ServerVersionInfo(version: "1", update: nil) }
    func healthWarnings() async throws(APIError) -> [HealthEntry] { [] }
}

@MainActor
private struct StatusModule: ServiceModule {
    let kind: ServiceKind
    let reports: Bool

    func librarySection(for instances: [ServiceInstance], context: ServiceContext) -> LibrarySection? { nil }
    func calendarSource(for instance: ServiceInstance, context: ServiceContext) -> (any CalendarSource)? { nil }
    func activitySource(for instance: ServiceInstance, context: ServiceContext) -> (any ActivitySource)? { nil }
    func testConnection(baseURL: URL, apiKey: String, context: ServiceContext) async throws(APIError) -> String { "1.0" }
    func statusSource(for instance: ServiceInstance, context: ServiceContext) -> (any ServiceStatusSource)? { reports ? NoStatus() : nil }
}

@MainActor
@Suite struct OverviewServersTests {
    @Test func overviewServersKeepsOrderAndSkipsDisabled() throws {
        let sonarr = ServiceKind(id: "sonarr", displayName: "Sonarr", systemImage: "tv", defaultPort: 8989)
        let beszel = ServiceKind(id: "beszel", displayName: "Beszel", systemImage: "gauge", defaultPort: 8090,
                                 probe: ProbeRule(path: "api/health", expect: .healthCode200))
        let secrets = InMemorySecretStore()
        let store = InstanceStore(defaults: UserDefaults(suiteName: "test.\(UUID().uuidString)")!, secrets: secrets)
        let environment = AppEnvironment(
            registry: ServiceRegistry(modules: [StatusModule(kind: sonarr, reports: true), StatusModule(kind: beszel, reports: false)]),
            instances: store,
            context: ServiceContext(http: HTTPClient(), connections: StaticConnectionProvider(secrets: secrets))
        )
        try store.add(ServiceInstance(kindID: "beszel", name: "Hub", baseURL: URL(string: "http://b")!), apiKey: "")
        try store.add(ServiceInstance(kindID: "sonarr", name: "Off", baseURL: URL(string: "http://o")!, isEnabled: false), apiKey: "k")
        try store.add(ServiceInstance(kindID: "sonarr", name: "TV", baseURL: URL(string: "http://s")!), apiKey: "k")

        let servers = environment.overviewServers()
        #expect(servers.map(\.instance.name) == ["TV", "Hub"])
        #expect(servers[0].status != nil)
        #expect(servers[1].status == nil)
        #expect(servers[1].probe == ProbeRule(path: "api/health", expect: .healthCode200))
    }
}
