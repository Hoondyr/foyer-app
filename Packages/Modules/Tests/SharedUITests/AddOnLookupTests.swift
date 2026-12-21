import Core
import Foundation
import SwiftUI
import Testing
@testable import SharedUI

@MainActor
private struct AddOnModule: ServiceModule {
    let kind: ServiceKind

    func librarySection(for instances: [ServiceInstance], context: ServiceContext) -> LibrarySection? { nil }
    func calendarSource(for instance: ServiceInstance, context: ServiceContext) -> (any CalendarSource)? { nil }
    func activitySource(for instance: ServiceInstance, context: ServiceContext) -> (any ActivitySource)? { nil }
    func testConnection(baseURL: URL, apiKey: String, context: ServiceContext) async throws(APIError) -> String { "1.0" }
}

@MainActor
@Suite struct AddOnLookupTests {
    static let sonarrKind = ServiceKind(id: "sonarr", displayName: "Sonarr", systemImage: "tv", defaultPort: 8989)
    static let radarrKind = ServiceKind(id: "radarr", displayName: "Radarr", systemImage: "film", defaultPort: 7878)
    static let bazarrKind = ServiceKind(id: "bazarr", displayName: "Bazarr", systemImage: "captions.bubble", defaultPort: 6767,
                                        links: ["sonarr", "radarr"], probePrefix: "api/system")

    let sonarr = ServiceInstance(kindID: "sonarr", name: "Sonarr", baseURL: URL(string: "http://s")!)
    let sonarr4K = ServiceInstance(kindID: "sonarr", name: "Sonarr 4K", baseURL: URL(string: "http://s4")!)
    let environment: AppEnvironment

    init() {
        let secrets = InMemorySecretStore()
        environment = AppEnvironment(
            registry: ServiceRegistry(modules: [AddOnModule(kind: Self.sonarrKind), AddOnModule(kind: Self.radarrKind), AddOnModule(kind: Self.bazarrKind)]),
            instances: InstanceStore(defaults: UserDefaults(suiteName: "test.\(UUID().uuidString)")!, secrets: secrets),
            context: ServiceContext(http: HTTPClient(), connections: StaticConnectionProvider(secrets: secrets))
        )
    }

    func bazarr(_ name: String, links: [String: UUID]?, enabled: Bool = true, kind: String = "bazarr") -> ServiceInstance {
        ServiceInstance(kindID: kind, name: name, baseURL: URL(string: "http://b")!, isEnabled: enabled, links: links)
    }

    func add(_ instances: ServiceInstance...) throws {
        for instance in instances { try environment.instances.add(instance, apiKey: "k") }
    }

    @Test func linkedEnabledAddOnIsFound() throws {
        let addOn = bazarr("Bazarr", links: ["sonarr": sonarr.id])
        try add(sonarr, addOn)
        #expect(environment.addOns(for: sonarr).map(\.instance.id) == [addOn.id])
        #expect(environment.addOns(for: sonarr).first?.module.kind == Self.bazarrKind)
    }

    @Test func disabledAddOnIgnored() throws {
        try add(sonarr, bazarr("Bazarr", links: ["sonarr": sonarr.id], enabled: false))
        #expect(environment.addOns(for: sonarr).isEmpty)
    }

    @Test func otherHostIgnored() throws {
        try add(sonarr, sonarr4K, bazarr("Bazarr", links: ["sonarr": sonarr4K.id]))
        #expect(environment.addOns(for: sonarr).isEmpty)
        #expect(environment.addOns(for: sonarr4K).count == 1)
    }

    @Test func firstOfKindWins() throws {
        let first = bazarr("First", links: ["sonarr": sonarr.id])
        try add(sonarr, first, bazarr("Second", links: ["sonarr": sonarr.id]))
        #expect(environment.addOns(for: sonarr).map(\.instance.id) == [first.id])
    }

    @Test func unknownKindIgnored() throws {
        try add(sonarr, bazarr("Ghost", links: ["sonarr": sonarr.id], kind: "plexwatch"))
        #expect(environment.addOns(for: sonarr).isEmpty)
    }

    @Test func noLinksIgnored() throws {
        try add(sonarr, bazarr("Old", links: nil))
        #expect(environment.addOns(for: sonarr).isEmpty)
    }

    @Test func defaultsPickOnlyServer() {
        let radarr = ServiceInstance(kindID: "radarr", name: "Radarr", baseURL: URL(string: "http://r")!)
        #expect(InstanceLinks.defaults(for: Self.bazarrKind, among: [sonarr, radarr]) == ["sonarr": sonarr.id, "radarr": radarr.id])
    }

    @Test func defaultsLeaveNoneWhenSeveral() {
        #expect(InstanceLinks.defaults(for: Self.bazarrKind, among: [sonarr, sonarr4K]) == [:])
    }

    @Test func defaultsSkipDisabledServers() {
        var off = sonarr4K
        off.isEnabled = false
        #expect(InstanceLinks.defaults(for: Self.bazarrKind, among: [sonarr, off]) == ["sonarr": sonarr.id])
    }
}
