import Core
import Foundation
import LibraryManagerCore
import LibraryManagerUI
import ProwlarrCore
import SharedUI
import SwiftUI

/// Registers Prowlarr: the Indexers card on Home, which opens the Prowlarr screen, and its health on the status board.
public struct ProwlarrModule: ServiceModule {
    public static let kind = ServiceKind(id: "prowlarr", displayName: "Prowlarr", systemImage: "magnifyingglass.circle", defaultPort: 9696, webLinks: webLinks)

    /// Checked against Prowlarr's frontend routes. Adding and editing indexers stays
    /// in the web UI; its indexer list is the home page.
    static let webLinks: [WebLink] = [
        WebLink(title: "Indexers", path: "", systemImage: "magnifyingglass.circle"),
        WebLink(title: "Indexer Proxies", path: "settings/indexers", systemImage: "network"),
        WebLink(title: "Apps", path: "settings/applications", systemImage: "square.stack.3d.up"),
        WebLink(title: "Download Clients", path: "settings/downloadclients", systemImage: "arrow.down.circle"),
        WebLink(title: "Connect", path: "settings/connect", systemImage: "bell"),
        WebLink(title: "Tags", path: "settings/tags", systemImage: "tag"),
        WebLink(title: "General", path: "settings/general", systemImage: "gearshape"),
        WebLink(title: "System", path: "system/status", systemImage: "info.circle"),
    ]

    public init() {}

    public var kind: ServiceKind { Self.kind }

    public func librarySection(for instances: [ServiceInstance], context: ServiceContext) -> LibrarySection? { nil }
    public func calendarSource(for instance: ServiceInstance, context: ServiceContext) -> (any CalendarSource)? { nil }
    public func activitySource(for instance: ServiceInstance, context: ServiceContext) -> (any ActivitySource)? { nil }

    public func statusSource(for instance: ServiceInstance, context: ServiceContext) -> (any ServiceStatusSource)? {
        ArrStatusSource(http: context.http, instance: instance, connections: context.connections, version: .v1)
    }

    public func testConnection(baseURL: URL, apiKey: String, context: ServiceContext) async throws(APIError) -> String {
        try await ProwlarrClient(http: context.http, connection: Connection(baseURL: baseURL, apiKey: apiKey)).status().version
    }

    @MainActor public func homeCards(for instances: [ServiceInstance], context: ServiceContext) -> [HomeCard] {
        guard !instances.isEmpty else { return [] }
        let card = HomeCard(id: IndexersCard.cardID, title: "Indexers", systemImage: "magnifyingglass.circle", slot: 550,
                            content: IndexersCard(instances: instances, context: context))
        return [card.opening { (screen: String) -> AnyView? in
            if screen == Self.screen { return AnyView(ProwlarrScreen(instances: instances, context: context)) }
            if screen == Self.searchScreen { return AnyView(ProwlarrSearchLoader(instances: instances, context: context)) }
            return nil
        }]
    }

    /// Indexer and app warnings open the Prowlarr screen instead of the web UI.
    /// Activity's Indexers switch (after Tracearr's Playing at 300): the same Prowlarr screen, with
    /// Activity's switch as its first row. Its own toolbar items show while it's chosen.
    @MainActor public func activitySegments(for instances: [ServiceInstance], context: ServiceContext) -> [ActivitySegment] {
        guard !instances.isEmpty else { return [] }
        return [ActivitySegment(id: "prowlarr.indexers", title: "Indexers", systemImage: "magnifyingglass.circle", order: 400) { header in
            AnyView(ProwlarrScreen(instances: instances, context: context, header: header))
        }]
    }

    @MainActor public func warningRoute(for warning: HealthWarning, instance: ServiceInstance) -> HomeRoute? {
        HealthWarning.prowlarrOpensApp(source: warning.source) ? HomeRoute(card: IndexersCard.cardID, screen: Self.screen) : nil
    }

    /// The screens the Indexers card pushes in Home's stack.
    static let screen = "prowlarr"
    static let searchScreen = "search"
}

/// The opened Prowlarr servers: a client per server that answered, and the ones that didn't.
struct ProwlarrConnections {
    var servers: [ServerClient<any ProwlarrServicing>] = []
    var failures: [ServerFailure] = []
    /// The address each server answered on, for Open in Web UI.
    var bases: [UUID: URL] = [:]

    var tags: [ServerTag] { servers.map(\.tag) }

    func client(for server: UUID) -> (any ProwlarrServicing)? {
        servers.first { $0.tag.id == server }?.client
    }

    static func open(_ instances: [ServiceInstance], context: ServiceContext) async -> ProwlarrConnections {
        var opened = ProwlarrConnections()
        for (instance, result) in await TickedConnections.connect(instances, context: context) {
            let tag = ServerTag(id: instance.id, name: instance.name)
            switch result {
            case let .success(connection):
                opened.servers.append(ServerClient(tag: tag, client: ProwlarrClient(http: context.http, connection: connection)))
                opened.bases[instance.id] = connection.baseURL
            case let .failure(error):
                opened.failures.append(ServerFailure(server: tag, error: error))
            }
        }
        return opened
    }
}

/// Actions the Home card and the Prowlarr screen share. Results go to the banner.
@MainActor
struct ProwlarrActions {
    let feedback: FeedbackCenter

    /// Tests every indexer, then reloads the list so new failures show.
    func testAll(_ model: IndexerListModel) async {
        feedback.begin("Testing indexers…")
        let outcome = await model.testAll()
        if outcome.isFailure { feedback.fail(outcome.message) } else { feedback.succeed(outcome.message) }
        await model.load()
    }

    /// Pushes the indexers to every app Prowlarr syncs to, one server after another.
    func syncApps(_ servers: [ServerClient<any ProwlarrServicing>]) async {
        for server in servers {
            let client = server.client
            let label = servers.count > 1 ? " on \(server.tag.name)" : ""
            _ = await feedback.command(Self.sync(label), start: { () async throws(APIError) -> Int? in
                try await client.syncAppIndexers()
            }, status: { (id: Int) async throws(APIError) -> CommandStatus in
                try await client.commandStatus(id: id)
            })
        }
    }

    static func sync(_ label: String) -> CommandFeedback {
        CommandFeedback(working: "Syncing app indexers\(label)…") { outcome in
            switch outcome {
            case nil: SearchFeedback.Result(text: "Sync started\(label)", isFailure: false)
            case .finished: SearchFeedback.Result(text: "Synced app indexers\(label)", isFailure: false)
            case let .failed(message): SearchFeedback.Result(text: "Sync failed: \(message)", isFailure: true)
            case .stillRunning: SearchFeedback.Result(text: "Still syncing app indexers\(label)", isFailure: false)
            }
        }
    }
}

/// A server's web UI page, at the address it answered on.
struct WebPageLink: View {
    let title: String
    let base: URL?
    var path = ""
    @Environment(\.openURL) private var openURL

    var body: some View {
        if let base {
            Button(title, systemImage: "safari") {
                openURL(WebLink(title: title, path: path, systemImage: "safari").url(base: base))
            }
        }
    }
}
