import Core
import Foundation
import Observation

/// Shared app state, injected with `.environment(_:)`.
@MainActor
@Observable
public final class AppEnvironment {
    public let registry: ServiceRegistry
    public let instances: InstanceStore
    public let context: ServiceContext
    /// Per instance, goes up whenever it switches between its main and fallback URL, so only
    /// that instance's open screens reload against the new address.
    private var routeRevisions: [UUID: Int] = [:]
    /// The URL each instance with a fallback is using right now.
    public private(set) var activeRoutes: [UUID: URL] = [:]
    private var failover: FailoverConnectionProvider?
    /// Times the Status card's reachability checks.
    public var prober: any URLProber = HTTPProber()
    private var networkWatcher: NetworkWatcher?

    public init(registry: ServiceRegistry, instances: InstanceStore, context: ServiceContext) {
        self.registry = registry
        self.instances = instances
        self.context = context
    }

    /// The production setup: Keychain for API keys, standard defaults, and main/fallback URL switching.
    public static func live(modules: [any ServiceModule]) -> AppEnvironment {
        let secrets = KeychainStore()
        let relay = RouteRelay()
        let registry = ServiceRegistry(modules: modules)
        // How each kind answers a reachability check (Bazarr: api/system/ping), read once from the modules.
        let rules = Dictionary(registry.kinds.map { ($0.id, $0.probe) }, uniquingKeysWith: { first, _ in first })
        let failover = FailoverConnectionProvider(secrets: secrets, prober: HTTPProber(), onRouteChange: { id, url in
            Task { @MainActor in relay.environment?.routeChanged(id, to: url) }
        }, probeRule: { rules[$0] ?? .arrPing() })
        let environment = AppEnvironment(
            registry: registry,
            instances: InstanceStore(defaults: .standard, secrets: secrets),
            context: ServiceContext(http: HTTPClient(), connections: failover)
        )
        relay.environment = environment
        environment.failover = failover
        environment.networkWatcher = NetworkWatcher { [weak environment] in
            Task { @MainActor in await environment?.networkMayHaveChanged() }
        }
        return environment
    }

    public func routeRevision(for id: UUID) -> Int { routeRevisions[id] ?? 0 }

    public func routeChanged(_ id: UUID, to url: URL) {
        activeRoutes[id] = url
        routeRevisions[id, default: 0] += 1
    }

    /// After a network change or when the app comes back: re-check every instance that has a
    /// fallback, so a switch shows up before the next request needs it.
    public func networkMayHaveChanged() async {
        guard let failover else { return }
        await failover.markStale()
        for instance in enabledInstances() where instance.fallbackURL != nil {
            if let connection = try? await failover.connection(for: instance), activeRoutes[instance.id] == nil {
                activeRoutes[instance.id] = connection.baseURL
            }
        }
    }

    /// Fills in which URL each instance with a fallback is using, for the Settings list.
    public func refreshActiveRoutes() async {
        guard let failover else { return }
        for instance in enabledInstances() where instance.fallbackURL != nil {
            if let connection = try? await failover.connection(for: instance) {
                activeRoutes[instance.id] = connection.baseURL
            }
        }
    }

    /// Enabled instances of every registered kind, in registration order.
    public func enabledInstances() -> [ServiceInstance] {
        registry.kinds.flatMap { kind in instances.instances(ofKind: kind.id).filter(\.isEnabled) }
    }

    /// Every enabled server that knows machines, with its source, for Home.
    public func machineSources() -> [(instance: ServiceInstance, source: any MachineSource)] {
        enabledInstances().compactMap { instance in
            registry.module(for: instance.kindID)?.machineSource(for: instance, context: context).map { (instance: instance, source: $0) }
        }
    }

    /// Every enabled server, with its kind's reachability check and status source, for Home's Status card.
    public func overviewServers() -> [OverviewServer] {
        enabledInstances().map { instance in
            let module = registry.module(for: instance.kindID)
            return OverviewServer(instance: instance, probe: module?.kind.probe ?? .arrPing(),
                                  status: module?.statusSource(for: instance, context: context))
        }
    }

    public func librarySections() -> [LibrarySection] {
        registry.kinds.compactMap { kind in
            let enabled = instances.instances(ofKind: kind.id).filter(\.isEnabled)
            guard !enabled.isEmpty else { return nil }
            return registry.module(for: kind.id)?.librarySection(for: enabled, context: context)
        }
    }
}

/// Lets the connection provider, which is made first, reach the environment it belongs to.
private final class RouteRelay: @unchecked Sendable {
    @MainActor weak var environment: AppEnvironment?
}
