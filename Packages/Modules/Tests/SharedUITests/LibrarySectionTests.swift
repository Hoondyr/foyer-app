import Core
import Foundation
import SwiftUI
import Testing
@testable import SharedUI

@MainActor
private struct SectionModule: ServiceModule {
    let kind: ServiceKind

    func librarySection(for instances: [ServiceInstance], context: ServiceContext) -> LibrarySection? {
        LibrarySection(id: kind.id, title: kind.displayName, systemImage: kind.systemImage, content: EmptyView())
    }
    func calendarSource(for instance: ServiceInstance, context: ServiceContext) -> (any CalendarSource)? { nil }
    func activitySource(for instance: ServiceInstance, context: ServiceContext) -> (any ActivitySource)? { nil }
    func testConnection(baseURL: URL, apiKey: String, context: ServiceContext) async throws(APIError) -> String { "1.0" }
}

@MainActor
@Suite struct LibrarySectionTests {
    @Test func resolveKeepsSavedSection() {
        #expect(LibrarySelection.resolve(saved: "radarr", available: ["sonarr", "radarr"]) == "radarr")
    }

    @Test func resolveFallsBackToFirst() {
        #expect(LibrarySelection.resolve(saved: "lidarr", available: ["sonarr", "radarr"]) == "sonarr")
        #expect(LibrarySelection.resolve(saved: "", available: ["radarr"]) == "radarr")
    }

    @Test func resolveWithNoSectionsIsNil() {
        #expect(LibrarySelection.resolve(saved: "sonarr", available: []) == nil)
    }

    @Test func sectionsOnlyForKindsWithEnabledServers() throws {
        let sonarr = ServiceKind(id: "sonarr", displayName: "Sonarr", systemImage: "tv", defaultPort: 8989)
        let radarr = ServiceKind(id: "radarr", displayName: "Radarr", systemImage: "film", defaultPort: 7878)
        let secrets = InMemorySecretStore()
        let environment = AppEnvironment(
            registry: ServiceRegistry(modules: [SectionModule(kind: sonarr), SectionModule(kind: radarr)]),
            instances: InstanceStore(defaults: UserDefaults(suiteName: "test.\(UUID().uuidString)")!, secrets: secrets),
            context: ServiceContext(http: HTTPClient(), connections: StaticConnectionProvider(secrets: secrets))
        )
        let url = URL(string: "https://example.com/")!
        try environment.instances.add(ServiceInstance(kindID: "sonarr", name: "TV", baseURL: url), apiKey: "k")
        var movies = ServiceInstance(kindID: "radarr", name: "Films", baseURL: url, isEnabled: false)
        try environment.instances.add(movies, apiKey: "k")
        #expect(environment.librarySections().map(\.id) == ["sonarr"])

        movies.isEnabled = true
        try environment.instances.update(movies, apiKey: nil)
        #expect(environment.librarySections().map(\.id) == ["sonarr", "radarr"])
    }
}
