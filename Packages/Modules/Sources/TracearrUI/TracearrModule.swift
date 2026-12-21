import Core
import Foundation
import SharedUI
import SwiftUI
import TracearrCore

/// Registers Tracearr: Now Playing and Today cards on Home, a Media tile on the machine that
/// runs the media server, and the Media screen (streams, history, violations). Signs in with
/// a key from Tracearr's Settings (`trr_pub_…`).
public struct TracearrModule: ServiceModule {
    public static let kind = ServiceKind(
        id: "tracearr", displayName: "Tracearr", systemImage: "play.tv", defaultPort: 3000,
        webLinks: [
            WebLink(title: "Rules", path: "rules", systemImage: "list.bullet.rectangle"),
            WebLink(title: "Media Servers", path: "settings/servers/connections", systemImage: "server.rack"),
        ],
        signIn: .apiKey, probe: ProbeRule(path: "health", expect: .statusOK), joinsMachine: true
    )

    public init() {}

    public var kind: ServiceKind { Self.kind }

    public func librarySection(for instances: [ServiceInstance], context: ServiceContext) -> LibrarySection? { nil }
    public func calendarSource(for instance: ServiceInstance, context: ServiceContext) -> (any CalendarSource)? { nil }
    public func activitySource(for instance: ServiceInstance, context: ServiceContext) -> (any ActivitySource)? { nil }

    public func testConnection(baseURL: URL, apiKey: String, context: ServiceContext) async throws(APIError) -> String {
        let client = TracearrClient(http: context.http, baseURL: baseURL, key: apiKey)
        let servers = try await client.servers()
        let names = servers.servers.filter { !$0.historical }.map(\.name)
        return (["Tracearr \(servers.tracearrVersion)"] + names).joined(separator: " · ")
    }

    static let nowPlayingCard = "tracearr.nowPlaying"
    static let todayCard = "tracearr.today"
    static let mediaScreen = "media"
    static func streamScreen(_ row: TracearrStreamRow) -> String { "stream:\(row.id)" }

    /// Home's cards push their screens through `homePush`, so tapping Home again pops them.
    @MainActor public func homeCards(for instances: [ServiceInstance], context: ServiceContext) -> [HomeCard] {
        let open: @MainActor (String) -> AnyView? = { screen in
            if screen == Self.mediaScreen { return AnyView(MediaScreen(instances: instances)) }
            guard screen.hasPrefix("stream:") else { return nil }
            let id = String(screen.dropFirst("stream:".count))
            if let row = TracearrHomeStore.shared.nowPlaying?.rows.first(where: { $0.id == id }) {
                return AnyView(StreamScreen(row: row, instances: instances, live: true))
            }
            return AnyView(ContentUnavailableView("Stream Ended", systemImage: "play.slash", description: Text("This stream is no longer playing.")))
        }
        return [
            HomeCard(
                id: Self.nowPlayingCard, title: "Now Playing", systemImage: "play.tv", slot: 50,
                content: NowPlayingCard(instances: instances), driver: NowPlayingDriver(instances: instances)
            ).opening(open),
            HomeCard(
                id: Self.todayCard, title: "Today", systemImage: "chart.bar", slot: 250,
                content: TodayCard(instances: instances), driver: TodayDriver(instances: instances)
            ).opening(open),
        ]
    }

    // MARK: Notifications

    public static let ruleViolation = AlertKind(id: "tracearr.violation", title: "Rule Violation", footer: "A Tracearr rule was broken.")

    public var alertKinds: [AlertKind] { [Self.ruleViolation] }

    @MainActor public func alertFeeds(for instances: [ServiceInstance], context: ServiceContext) -> [AlertFeed] {
        instances.map { instance in
            let client = LazyTracearrClient(instance: instance, context: context)
            return AlertFeed(kind: Self.ruleViolation, serverID: instance.id) {
                guard let page = try? await client.violations(cursor: nil) else { return nil }
                return page.items.map { violation in
                    AlertItem(id: violation.id, title: violation.ruleName,
                              body: [violation.username, violation.mediaTitle, violation.serverName].compactMap { $0 }.joined(separator: " · "),
                              route: .home)
                }
            }
        }
    }

    public func machineSource(for instance: ServiceInstance, context: ServiceContext) -> (any MachineSource)? {
        TracearrMachines(instance: instance, client: LazyTracearrClient(instance: instance, context: context))
    }

    @MainActor public func machineTiles(for machine: MachineSummary, instance: ServiceInstance, context: ServiceContext) -> [MachineTile] {
        let badge: String? = if machine.status == .down, machine.activeStreams == nil {
            "Can't reach"
        } else if let streams = machine.activeStreams {
            streams == 0 ? "Nothing playing" : "\(streams) playing"
        } else {
            nil
        }
        return [MachineTile(
            id: "tracearr.media.\(instance.id)", key: "media", title: "Media", systemImage: "play.tv",
            badge: badge, troubled: machine.status == .down, order: .media,
            destination: AnyView(MediaScreen(instances: [instance]))
        )]
    }

    public func statusSource(for instance: ServiceInstance, context: ServiceContext) -> (any ServiceStatusSource)? {
        TracearrStatus(client: LazyTracearrClient(instance: instance, context: context))
    }
}

/// Opens the connection (main or fallback address, and the key) on each call.
struct LazyTracearrClient: TracearrServicing {
    let instance: ServiceInstance
    let context: ServiceContext

    private func client() async throws(APIError) -> TracearrClient {
        let connection = try await context.connections.connection(for: instance)
        return TracearrClient(http: context.http, baseURL: connection.baseURL, key: connection.apiKey)
    }

    func servers() async throws(APIError) -> TracearrServers { try await client().servers() }
    func streams() async throws(APIError) -> TracearrStreams { try await client().streams() }
    func today(timeZone: TimeZone) async throws(APIError) -> TracearrToday { try await client().today(timeZone: timeZone) }
    func history(cursor: String?, userID: String?) async throws(APIError) -> TracearrPage<TracearrPlay> {
        try await client().history(cursor: cursor, userID: userID)
    }
    func violations(cursor: String?) async throws(APIError) -> TracearrPage<TracearrViolation> { try await client().violations(cursor: cursor) }
    func violation(id: String) async throws(APIError) -> TracearrViolation { try await client().violation(id: id) }
    func users() async throws(APIError) -> [TracearrUser] { try await client().users() }
    func stopStream(id: String, message: String?) async throws(APIError) { try await client().stopStream(id: id, message: message) }
    func activity(period: TracearrPeriod, timeZone: TimeZone) async throws(APIError) -> TracearrActivity {
        try await client().activity(period: period, timeZone: timeZone)
    }
    func libraries() async throws(APIError) -> [TracearrLibrary] { try await client().libraries() }
    func topMedia(kind: TracearrTopMedia.Kind, days: Int) async throws(APIError) -> [TracearrTopMedia] {
        try await client().topMedia(kind: kind, days: days)
    }
    func userStats(id: String) async throws(APIError) -> TracearrUserStats { try await client().userStats(id: id) }
    func media(id: String) async throws(APIError) -> TracearrMedia { try await client().media(id: id) }
}

extension AppEnvironment {
    /// The Tracearr servers among `instances` that are switched on, each with the address it
    /// answers on now (for posters).
    @MainActor func tracearrServers(_ instances: [ServiceInstance]) -> [TracearrServer] {
        instances.filter(\.isEnabled).map { instance in
            TracearrServer(
                tag: ServerTag(id: instance.id, name: instance.name),
                baseURL: activeRoutes[instance.id] ?? instance.baseURL,
                client: LazyTracearrClient(instance: instance, context: context)
            )
        }
    }

    /// Reload keys for these servers: a new key, a toggle or an address switch loads again.
    @MainActor func tracearrKey(_ instances: [ServiceInstance]) -> [InstanceLoadKey] {
        instances.map { InstanceLoadKey(instance: $0, revision: self.instances.revision, route: routeRevision(for: $0.id)) }
    }
}
