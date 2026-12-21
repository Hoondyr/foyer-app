import BeszelCore
import Core
import Foundation
import SharedUI
import SwiftUI

/// Registers Beszel: machines for Home, read only. Signs in with email and
/// password (or a Beszel API key on versions that have them).
public struct BeszelModule: ServiceModule {
    public static let kind = ServiceKind(
        id: "beszel", displayName: "Beszel", systemImage: "gauge.with.dots.needle.67percent", defaultPort: 8090,
        webLinks: webLinks, signIn: .emailPassword,
        probe: ProbeRule(path: "api/health", expect: .healthCode200),
        machineLink: "system/{id}"
    )

    static let webLinks: [WebLink] = [
        WebLink(title: "Containers", path: "containers", systemImage: "shippingbox"),
        WebLink(title: "S.M.A.R.T.", path: "smart", systemImage: "internaldrive"),
        WebLink(title: "Notifications", path: "settings/notifications", systemImage: "bell"),
        WebLink(title: "Settings", path: "settings/general", systemImage: "gearshape"),
    ]

    public init() {}

    public var kind: ServiceKind { Self.kind }

    public func librarySection(for instances: [ServiceInstance], context: ServiceContext) -> LibrarySection? { nil }
    public func calendarSource(for instance: ServiceInstance, context: ServiceContext) -> (any CalendarSource)? { nil }
    public func activitySource(for instance: ServiceInstance, context: ServiceContext) -> (any ActivitySource)? { nil }

    public func testConnection(baseURL: URL, apiKey: String, context: ServiceContext) async throws(APIError) -> String {
        try await BeszelClient(http: context.http, connection: Connection(baseURL: baseURL, apiKey: apiKey), session: BeszelSession()).version()
    }

    public func machineSource(for instance: ServiceInstance, context: ServiceContext) -> (any MachineSource)? {
        BeszelMachines(server: ServerTag(id: instance.id, name: instance.name), client: LazyBeszelClient(instance: instance, context: context))
    }

    @MainActor public func machineScreen(for machine: MachineSummary, instance: ServiceInstance, context: ServiceContext) -> AnyView? {
        AnyView(MachineScreen(machine: machine, instance: instance, client: LazyBeszelClient(instance: instance, context: context)))
    }

    /// Charts, for Home's one-machine card shortcuts. The machine screen builds its own tiles
    /// from its loaded model, so it doesn't use this.
    @MainActor public func machineTiles(for machine: MachineSummary, instance: ServiceInstance, context: ServiceContext) -> [MachineTile] {
        let client = LazyBeszelClient(instance: instance, context: context)
        let saved = UserDefaults.standard.string(forKey: "beszel.chartRange").flatMap(ChartRange.init(rawValue:)) ?? .hour
        return [MachineTile(id: "beszel.charts", title: "Charts", systemImage: "chart.xyaxis.line", badge: saved.title, order: .charts,
                            destination: AnyView(ChartsEntry(machine: machine, client: client, range: saved)))]
    }

    @MainActor public func machineCardDetails(for machine: MachineSummary, instance: ServiceInstance, context: ServiceContext) -> AnyView? {
        AnyView(MachineFacts(machine: machine, client: LazyBeszelClient(instance: instance, context: context)))
    }
}

/// One sign-in session per Beszel server, kept for the app's lifetime so cards and screens
/// share a token.
final class BeszelSessions: @unchecked Sendable {
    static let shared = BeszelSessions()
    private let lock = NSLock()
    private var sessions: [UUID: BeszelSession] = [:]

    func session(for id: UUID) -> BeszelSession {
        lock.withLock {
            if let session = sessions[id] { return session }
            let session = BeszelSession()
            sessions[id] = session
            return session
        }
    }
}

/// Resolves the connection (main or fallback URL, saved login) on every call.
struct LazyBeszelClient: BeszelServicing {
    let instance: ServiceInstance
    let context: ServiceContext

    private func client() async throws(APIError) -> BeszelClient {
        BeszelClient(
            http: context.http, connection: try await context.connections.connection(for: instance),
            session: BeszelSessions.shared.session(for: instance.id)
        )
    }

    func systems() async throws(APIError) -> [BeszelSystem] { try await client().systems() }
    func details(system: String) async throws(APIError) -> SystemDetails? { try await client().details(system: system) }
    func stats(system: String, range: ChartRange, now: Date) async throws(APIError) -> [StatsRecord] { try await client().stats(system: system, range: range, now: now) }
    func latestStats(system: String) async throws(APIError) -> StatsRecord? { try await client().latestStats(system: system) }
    func containerStats(system: String, range: ChartRange, now: Date) async throws(APIError) -> [ContainerStatsRecord] {
        try await client().containerStats(system: system, range: range, now: now)
    }
    func containers(system: String) async throws(APIError) -> [BeszelContainer] { try await client().containers(system: system) }
    func alerts(system: String) async throws(APIError) -> [BeszelAlert] { try await client().alerts(system: system) }
    func smartDevices(system: String) async throws(APIError) -> [SmartDevice] { try await client().smartDevices(system: system) }
    func zfsPools(system: String) async throws(APIError) -> [ZfsPool] { try await client().zfsPools(system: system) }
    func version() async throws(APIError) -> String { try await client().version() }
}
