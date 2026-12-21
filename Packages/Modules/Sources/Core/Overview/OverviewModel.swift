import Foundation
import Observation

public struct ServerVersionInfo: Sendable, Equatable {
    public let version: String?
    public let update: String?
    public init(version: String?, update: String?) {
        self.version = version
        self.update = update
    }
}

/// What a server can say about itself for the Overview: its version and its health list.
public protocol ServiceStatusSource: Sendable {
    func versionInfo() async throws(APIError) -> ServerVersionInfo
    func healthWarnings() async throws(APIError) -> [HealthEntry]
}

public struct OverviewServer: Sendable {
    public let instance: ServiceInstance
    public let probe: ProbeRule
    public let status: (any ServiceStatusSource)?
    public init(instance: ServiceInstance, probe: ProbeRule, status: (any ServiceStatusSource)?) {
        self.instance = instance
        self.probe = probe
        self.status = status
    }
}

public struct ServerStatusRow: Identifiable, Sendable, Equatable {
    public enum State: Sendable, Equatable {
        case up(milliseconds: Int)
        case down(String)
    }
    public let server: ServerTag
    public let kindID: String
    public let state: State
    public let usingFallback: Bool
    public let version: String?
    public let update: String?
    public var id: UUID { server.id }
}

/// Loads Home's status board and health warnings from every server at once. One
/// server that is down or refuses the key never hides the others.
@MainActor
@Observable
public final class OverviewModel {
    public private(set) var rows: [ServerStatusRow] = []
    public private(set) var warnings: [HealthWarning] = []
    public private(set) var loaded = false

    private let servers: [OverviewServer]
    private let connections: any ConnectionProvider
    private let prober: any URLProber
    private let now: @Sendable () -> ContinuousClock.Instant

    public init(servers: [OverviewServer], connections: any ConnectionProvider, prober: any URLProber,
                now: @escaping @Sendable () -> ContinuousClock.Instant = { .now }) {
        self.servers = servers
        self.connections = connections
        self.prober = prober
        self.now = now
    }

    /// Pull to refresh and the 30-second loop can overlap; only the newest load's answer is kept.
    private var generation = 0

    public func load() async {
        generation += 1
        let mine = generation
        let connections = connections, prober = prober, now = now
        let results = await withTaskGroup(of: (Int, ServerStatusRow, [HealthWarning]).self) { group in
            for (index, server) in servers.enumerated() {
                group.addTask {
                    let (row, warnings) = await Self.check(server, connections: connections, prober: prober, now: now)
                    return (index, row, warnings)
                }
            }
            var collected: [(Int, ServerStatusRow, [HealthWarning])] = []
            for await result in group { collected.append(result) }
            return collected.sorted { $0.0 < $1.0 }
        }
        guard !Task.isCancelled, mine == generation else { return }
        rows = results.map(\.1)
        warnings = HealthWarning.sorted(results.flatMap(\.2))
        loaded = true
    }

    nonisolated private static func check(
        _ server: OverviewServer, connections: any ConnectionProvider, prober: any URLProber,
        now: @Sendable () -> ContinuousClock.Instant
    ) async -> (ServerStatusRow, [HealthWarning]) {
        let instance = server.instance
        let tag = ServerTag(id: instance.id, name: instance.name)
        func row(_ state: ServerStatusRow.State, fallback: Bool = false, info: ServerVersionInfo? = nil) -> ServerStatusRow {
            ServerStatusRow(server: tag, kindID: instance.kindID, state: state, usingFallback: fallback,
                            version: info?.version, update: info?.update)
        }

        let connection: Connection
        do {
            connection = try await connections.connection(for: instance)
        } catch {
            return (row(.down(Self.isSignIn(error) ? "Not signed in" : "Not reachable")), [])
        }
        let fallback = instance.fallbackURL != nil && instance.fallbackURL == connection.baseURL

        let started = now()
        guard await prober.answers(connection.baseURL, rule: server.probe, timeout: .seconds(5)) else {
            return (row(.down("Not reachable"), fallback: fallback), [])
        }
        let elapsed = started.duration(to: now())
        let milliseconds = Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)

        guard let status = server.status else { return (row(.up(milliseconds: milliseconds), fallback: fallback), []) }
        async let info = Self.versionResult(status)
        async let entries = try? status.healthWarnings()
        let (versionInfo, health) = await (info, entries)
        // The ping needs no key, so a wrong key only shows up here.
        if case let .failure(error) = versionInfo, Self.isSignIn(error) {
            return (row(.down("Not signed in"), fallback: fallback), [])
        }
        return (row(.up(milliseconds: milliseconds), fallback: fallback, info: try? versionInfo.get()),
                HealthWarning.from(health ?? [], server: tag))
    }

    nonisolated private static func versionResult(_ status: any ServiceStatusSource) async -> Result<ServerVersionInfo, APIError> {
        do { return .success(try await status.versionInfo()) } catch { return .failure(error) }
    }

    nonisolated private static func isSignIn(_ error: APIError) -> Bool {
        error == .unauthorized || error == .missingAPIKey
    }
}
