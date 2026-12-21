import Core
import Foundation
import Testing
@testable import SharedUI

@MainActor
@Suite struct AppEnvironmentRouteTests {
    func environment() -> AppEnvironment {
        let secrets = InMemorySecretStore()
        return AppEnvironment(
            registry: ServiceRegistry(modules: []),
            instances: InstanceStore(defaults: UserDefaults(suiteName: "test.\(UUID().uuidString)")!, secrets: secrets),
            context: ServiceContext(http: HTTPClient(), connections: StaticConnectionProvider(secrets: secrets))
        )
    }

    @Test func routeChangeBumpsRevision() {
        let environment = environment()
        let id = UUID()
        let url = URL(string: "https://sonarr.example.com/")!
        let other = UUID()
        #expect(environment.routeRevision(for: id) == 0)
        environment.routeChanged(id, to: url)
        #expect(environment.routeRevision(for: id) == 1)
        // Only screens for the instance that switched reload.
        #expect(environment.routeRevision(for: other) == 0)
        #expect(environment.activeRoutes[id] == url)
    }
}
