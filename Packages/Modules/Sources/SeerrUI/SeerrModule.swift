import Core
import Foundation
import SeerrCore
import SharedUI
import SwiftUI

/// Registers Seerr (Overseerr and Jellyseerr merged): a Requests card on Home, a Discover
/// button in Home's top bar, and the Requests,
/// Discover and title screens they open. Signs in with the API key from Seerr's Settings > General.
public struct SeerrModule: ServiceModule {
    public static let kind = ServiceKind(
        id: "seerr", displayName: "Seerr", systemImage: "person.crop.circle.badge.questionmark", defaultPort: 5055,
        webLinks: [
            WebLink(title: "Requests", path: "requests", systemImage: "tray.full"),
            WebLink(title: "Issues", path: "issues", systemImage: "exclamationmark.bubble"),
            WebLink(title: "Users", path: "users", systemImage: "person.2"),
            WebLink(title: "Settings", path: "settings", systemImage: "gearshape"),
        ],
        signIn: .apiKey, probe: ProbeRule(path: "api/v1/status", expect: .version)
    )

    public init() {}

    public var kind: ServiceKind { Self.kind }

    public func librarySection(for instances: [ServiceInstance], context: ServiceContext) -> LibrarySection? { nil }
    public func calendarSource(for instance: ServiceInstance, context: ServiceContext) -> (any CalendarSource)? { nil }
    public func activitySource(for instance: ServiceInstance, context: ServiceContext) -> (any ActivitySource)? { nil }

    // MARK: Notifications

    public static let newRequest = AlertKind(id: "seerr.request", title: "New Request", footer: "A Seerr request waiting for approval.")

    public var alertKinds: [AlertKind] { [Self.newRequest] }

    @MainActor public func alertFeeds(for instances: [ServiceInstance], context: ServiceContext) -> [AlertFeed] {
        instances.map { instance in
            let client = LazySeerrClient(instance: instance, context: context)
            let server = instance.name
            return AlertFeed(kind: Self.newRequest, serverID: instance.id) {
                guard let page = try? await client.requests(filter: .pending, sort: .added, skip: 0, take: 20) else { return nil }
                return page.results.map { request in
                    let what = request.type == .tv ? "a series" : "a movie"
                    let who = request.requestedBy?.displayName ?? "Someone"
                    return AlertItem(id: "\(request.id)", title: "New Request",
                                     body: "\(who) requested \(what)\(request.is4k ? " in 4K" : "") on \(server).", route: .home)
                }
            }
        }
    }

    public func testConnection(baseURL: URL, apiKey: String, context: ServiceContext) async throws(APIError) -> String {
        let client = SeerrClient(http: context.http, connection: Connection(baseURL: baseURL, apiKey: apiKey))
        let status = try await client.status(checkUpdate: false)
        // The key is checked by a call that needs it.
        _ = try await client.requestCount()
        return "Seerr \(status.version)"
    }

    public func statusSource(for instance: ServiceInstance, context: ServiceContext) -> (any ServiceStatusSource)? {
        SeerrStatus(client: LazySeerrClient(instance: instance, context: context))
    }

    static let cardID = "seerr.requests"
    static let requestsScreen = "requests"
    static let discoverScreen = "discover"

    static func titleScreen(server: UUID, id: SeerrTitleID) -> String {
        "title:\(server.uuidString):\(id.type.rawValue):\(id.tmdbId)"
    }

    @MainActor public func homeCards(for instances: [ServiceInstance], context: ServiceContext) -> [HomeCard] {
        guard !instances.isEmpty else { return [] }
        let card = HomeCard(
            id: Self.cardID, title: "Requests", systemImage: "tray.full", slot: 150,
            content: RequestsCard(instances: instances), driver: RequestsCardDriver(instances: instances)
        )
        return [card.opening { (screen: String) -> AnyView? in
            switch screen {
            case Self.requestsScreen: return AnyView(RequestsScreen(instances: instances))
            case Self.discoverScreen: return AnyView(DiscoverScreen(instances: instances))
            default:
                let parts = screen.split(separator: ":").map(String.init)
                guard parts.count == 4, parts[0] == "title", let server = UUID(uuidString: parts[1]),
                      let tmdb = Int(parts[3]) else { return nil }
                let id = SeerrTitleID(type: SeerrMediaType(rawValue: parts[2]) ?? .movie, tmdbId: tmdb)
                return AnyView(TitleLoader(instances: instances, server: server, id: id))
            }
        }]
    }

    @MainActor public func homeActions(for instances: [ServiceInstance], context: ServiceContext) -> [HomeAction] {
        guard !instances.isEmpty else { return [] }
        return [HomeAction(id: "seerr.discover", title: "Discover", systemImage: "sparkle.magnifyingglass",
                           route: HomeRoute(card: Self.cardID, screen: Self.discoverScreen))]
    }
}

/// Opens the connection (main or fallback address, and the key) on each call.
struct LazySeerrClient: SeerrServicing {
    let instance: ServiceInstance
    let context: ServiceContext

    private func client() async throws(APIError) -> SeerrClient {
        SeerrClient(http: context.http, connection: try await context.connections.connection(for: instance))
    }

    func status(checkUpdate: Bool) async throws(APIError) -> SeerrServerStatus { try await client().status(checkUpdate: checkUpdate) }
    func cachesImages() async throws(APIError) -> Bool { try await client().cachesImages() }
    func requests(filter: SeerrRequestFilter, sort: SeerrRequestSort, skip: Int, take: Int) async throws(APIError) -> SeerrPage<SeerrRequest> {
        try await client().requests(filter: filter, sort: sort, skip: skip, take: take)
    }
    func requestCount() async throws(APIError) -> SeerrRequestCount { try await client().requestCount() }
    func approve(_ id: Int) async throws(APIError) -> SeerrRequest { try await client().approve(id) }
    func decline(_ id: Int) async throws(APIError) -> SeerrRequest { try await client().decline(id) }
    func retry(_ id: Int) async throws(APIError) -> SeerrRequest { try await client().retry(id) }
    func deleteRequest(_ id: Int) async throws(APIError) { try await client().deleteRequest(id) }
    func title(_ id: SeerrTitleID) async throws(APIError) -> SeerrTitle { try await client().title(id) }
    func ratings(_ id: SeerrTitleID) async throws(APIError) -> SeerrRatings { try await client().ratings(id) }
    func trending(page: Int, type: SeerrMediaType?) async throws(APIError) -> SeerrPage<SeerrTitle> {
        try await client().trending(page: page, type: type)
    }
    func search(_ query: String, page: Int) async throws(APIError) -> SeerrPage<SeerrTitle> { try await client().search(query, page: page) }
    func arrServers(_ type: SeerrMediaType) async throws(APIError) -> [SeerrArrServer] { try await client().arrServers(type) }
    func arrOptions(_ type: SeerrMediaType, serverID: Int) async throws(APIError) -> SeerrArrOptions {
        try await client().arrOptions(type, serverID: serverID)
    }
    func arrAddresses(_ type: SeerrMediaType) async throws(APIError) -> [SeerrArrAddress] { try await client().arrAddresses(type) }
    func request(_ new: SeerrNewRequest) async throws(APIError) -> SeerrRequest { try await client().request(new) }
}

extension AppEnvironment {
    /// The Seerr servers among `instances` that are switched on, each with the address it
    /// answers on now (for posters and web links).
    @MainActor func seerrServers(_ instances: [ServiceInstance]) -> [SeerrServer] {
        instances.filter(\.isEnabled).map { instance in
            SeerrServer(
                tag: ServerTag(id: instance.id, name: instance.name),
                baseURL: activeRoutes[instance.id] ?? instance.baseURL,
                client: LazySeerrClient(instance: instance, context: context)
            )
        }
    }

    /// Reload keys for these servers: a new key, a toggle or an address switch loads again.
    @MainActor func seerrKey(_ instances: [ServiceInstance]) -> [InstanceLoadKey] {
        instances.map { InstanceLoadKey(instance: $0, revision: self.instances.revision, route: routeRevision(for: $0.id)) }
    }
}

extension SeerrTitleStatus {
    var color: Color { seerrColor(colorName) }
}

/// Seerr's status colours by name (green, purple, yellow, red, gray).
func seerrColor(_ name: String) -> Color {
    switch name {
    case "green": .green
    case "purple": .purple
    case "yellow": .yellow
    case "red": .red
    default: .secondary
    }
}

extension SeerrRequestRow {
    var poster: ImageSource? { SeerrImages.poster(title?.posterPath, base: baseURL) }
    var titleID: SeerrTitleID? {
        request.tmdbID.map { SeerrTitleID(type: request.type == .tv ? .tv : .movie, tmdbId: $0) }
    }
    var statusLabel: String { SeerrRequestBadge.label(request) }
    var statusColor: Color { seerrColor(SeerrRequestBadge.colorName(request)) }

    /// "Movie · Alex · 2 h ago" (4K adds a chip in the row).
    var detailLine: String {
        var parts = [kindLine]
        if let who = request.requestedBy?.displayName { parts.append(who) }
        if let when = request.createdAt { parts.append(when.formatted(.relative(presentation: .named, unitsStyle: .abbreviated))) }
        return parts.joined(separator: " · ")
    }
}

/// A web page on the Seerr server, in Safari.
struct SeerrWebLink: View {
    let title: String
    let base: URL
    var path = ""
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button(title, systemImage: "safari") {
            openURL(WebLink(title: title, path: path, systemImage: "safari").url(base: base))
        }
    }
}
