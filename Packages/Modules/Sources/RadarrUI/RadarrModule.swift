import Core
import Foundation
import LibraryManagerCore
import LibraryManagerUI
import RadarrCore
import SharedUI
import SwiftUI

/// Registers Radarr with the app: the Movies tab, calendar releases and queue items.
public struct RadarrModule: ServiceModule {
    public static let kind = ServiceKind(id: "radarr", displayName: "Radarr", systemImage: "film", defaultPort: 7878, webLinks: webLinks)

    static let webLinks: [WebLink] = [
        WebLink(title: "Media Management", path: "settings/mediamanagement", systemImage: "folder"),
        WebLink(title: "Profiles", path: "settings/profiles", systemImage: "slider.horizontal.3"),
        WebLink(title: "Custom Formats", path: "settings/customformats", systemImage: "list.bullet.rectangle"),
        WebLink(title: "Indexers", path: "settings/indexers", systemImage: "magnifyingglass"),
        WebLink(title: "Download Clients", path: "settings/downloadclients", systemImage: "arrow.down.circle"),
        WebLink(title: "Import Lists", path: "settings/importlists", systemImage: "list.bullet"),
        WebLink(title: "Connect", path: "settings/connect", systemImage: "bell"),
        WebLink(title: "Tags", path: "settings/tags", systemImage: "tag"),
        WebLink(title: "System", path: "system/status", systemImage: "gearshape"),
        WebLink(title: "Collections", path: "collections", systemImage: "square.stack"),
        WebLink(title: "Discover", path: "add/discover", systemImage: "sparkles"),
        WebLink(title: "Library Import", path: "add/import", systemImage: "square.and.arrow.down"),
    ]

    public init() {}

    public var kind: ServiceKind { Self.kind }

    public func librarySection(for instances: [ServiceInstance], context: ServiceContext) -> LibrarySection? {
        guard !instances.isEmpty else { return nil }
        return LibrarySection(id: kind.id, title: "Movies", systemImage: "film", content: RadarrLibraryRoot(instances: instances, context: context))
    }

    public func calendarSource(for instance: ServiceInstance, context: ServiceContext) -> (any CalendarSource)? {
        RadarrCalendarSource(instance: instance, http: context.http, connections: context.connections)
    }

    public func activitySource(for instance: ServiceInstance, context: ServiceContext) -> (any ActivitySource)? {
        RadarrActivitySource(instance: instance, http: context.http, connections: context.connections)
    }

    public func historySource(for instance: ServiceInstance, context: ServiceContext) -> (any HistorySource)? {
        RadarrHistorySource(instance: instance, http: context.http, connections: context.connections)
    }

    public func statusSource(for instance: ServiceInstance, context: ServiceContext) -> (any ServiceStatusSource)? {
        ArrStatusSource(http: context.http, instance: instance, connections: context.connections, version: .v3)
    }

    public func testConnection(baseURL: URL, apiKey: String, context: ServiceContext) async throws(APIError) -> String {
        try await RadarrClient(http: context.http, connection: Connection(baseURL: baseURL, apiKey: apiKey)).status().version
    }

    public func manualImportView(
        for item: ActivityItem, instance: ServiceInstance, context: ServiceContext,
        onImported: @escaping @MainActor () -> Void
    ) -> AnyView? {
        guard let downloadID = item.downloadID else { return nil }
        return AnyView(ManualImportScreen(title: item.title, source: .download(downloadID), onImported: onImported) {
            () async throws(APIError) -> any ManualImporting in
            let connection = try await context.connections.connection(for: instance)
            return RadarrClient(http: context.http, connection: connection).manualImporter()
        })
    }

    public func detailView(mediaID: Int, instance: ServiceInstance, context: ServiceContext) -> AnyView? {
        AnyView(RadarrDetailLoader(mediaID: mediaID, instance: instance, context: context))
    }
}

/// Opens one movie's detail screen on its own, for example from the calendar.
struct RadarrDetailLoader: View {
    let mediaID: Int
    let instance: ServiceInstance
    let context: ServiceContext

    @State private var session: RadarrSession?
    @State private var error: APIError?

    var body: some View {
        Group {
            if let session {
                MovieDetailScreen(movieID: mediaID, session: session, onChange: { _ in }, onDelete: {})
            } else if let error {
                ContentUnavailableView("Can't Open \(instance.name)", systemImage: "exclamationmark.triangle", description: Text(error.userMessage))
            } else {
                ProgressView()
            }
        }
        .task(id: instance) {
            do throws(APIError) {
                let connection = try await context.connections.connection(for: instance)
                session = RadarrSession(client: RadarrClient(http: context.http, connection: connection), connection: connection, instance: instance)
            } catch {
                self.error = error
            }
        }
    }
}

/// A resolved Radarr instance: its client plus the connection (for authenticated images).
struct RadarrSession: Identifiable {
    let client: RadarrClient
    let connection: Connection
    /// The server this session talks to, for history items.
    let instance: ServiceInstance

    var id: UUID { instance.id }
    var tag: ServerTag { ServerTag(id: instance.id, name: instance.name) }
}

/// A movie on one server.
struct MovieRoute: Hashable {
    let server: UUID
    let id: Int
}

/// The Movies section: connects to every ticked server, then shows their libraries as one list.
struct RadarrLibraryRoot: View {
    let instances: [ServiceInstance]
    let context: ServiceContext

    /// The single server picked before ticks existed; read once to carry the choice over.
    @AppStorage("radarr.selectedInstance") private var legacyID = ""
    @AppStorage("radarr.tickedInstances") private var tickedRaw = ""
    @State private var sessions: [RadarrSession] = []
    @State private var connectFailures: [ServerFailure] = []
    @State private var error: APIError?
    @State private var gate = LoadGate<[InstanceLoadKey]>()
    @State private var path = NavigationPath()
    @Environment(\.libraryPopToRoot) private var popToRoot
    @Environment(\.isLibrarySectionActive) private var isActive
    @State private var shownKey: ShownServers?
    /// Bumped by pull to refresh while a ticked server couldn't be reached, to try it again.
    @State private var connectRetry = 0
    @Environment(AppEnvironment.self) private var environment

    private var tickedIDs: [UUID] {
        ServerTicks.resolve(saved: tickedRaw, legacy: legacyID, available: instances.map(\.id))
    }

    private var ticked: [ServiceInstance] {
        let ids = tickedIDs
        return instances.filter { ids.contains($0.id) }
    }

    private var loadKey: [InstanceLoadKey] {
        ticked.map { InstanceLoadKey(instance: $0, revision: environment.instances.revision, route: environment.routeRevision(for: $0.id)) }
    }

    private var errorTitle: String {
        ticked.count == 1 ? "Can't Open \(ticked[0].name)" : "Can't Open Servers"
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if !sessions.isEmpty {
                    MovieListScreen(sessions: sessions, connectFailures: connectFailures)
                        // Keyed by the servers on screen, not the ones just ticked, so the old list
                        // stays until the new servers answer instead of the whole screen blanking.
                        .id(shownKey)
                        .environment(\.retryServerConnections) { connectRetry += 1 }
                        .environment(\.libraryPush) { path.append($0) }
                } else if let error {
                    ContentUnavailableView(errorTitle, systemImage: "exclamationmark.triangle", description: Text(error.userMessage))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .librarySwitchInset(true)
                        // The title shows while loading too, so the first open doesn't flash without it.
                        .navigationTitle("Movies")
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .librarySwitchInset(true)
                        // The title shows while loading too, so the first open doesn't flash without it.
                        .navigationTitle("Movies")
                }
            }
            .toolbar {
                if instances.count > 1 {
                    ToolbarItem(placement: .topBarLeading) {
                        ServerTickMenu(instances: instances, ticked: tickedIDs) { tickedRaw = ServerTicks.encode($0) }
                    }
                }
            }
        }
        // Tapping the Library tab again goes back to the list, as other tabs do.
        .onChange(of: popToRoot) { if isActive { path = NavigationPath() } }
        .task(id: RootLoadID(key: loadKey, retry: connectRetry)) {
            // Coming back to the Library runs this again with the same key: keep what's on screen.
            guard gate.start(loadKey) else { return }
            let key = loadKey
            // Keep the current list on screen while the new servers connect (usually a moment),
            // so ticking a server only changes the list, not the whole screen.
            let results = await TickedConnections.connect(ticked, context: context)
            // A slow answer for servers you've since changed is dropped.
            guard key == loadKey, !Task.isCancelled else { return }
            var opened: [RadarrSession] = []
            var failed: [ServerFailure] = []
            for (instance, result) in results {
                switch result {
                case let .success(connection):
                    opened.append(RadarrSession(client: RadarrClient(http: context.http, connection: connection), connection: connection, instance: instance))
                case let .failure(error):
                    failed.append(ServerFailure(server: ServerTag(id: instance.id, name: instance.name), error: error))
                }
            }
            guard !opened.isEmpty else {
                // Nothing to show; not marked as loaded, so coming back tries again.
                sessions = []
                error = failed.first?.error
                return
            }
            // With a server unreachable the load isn't marked done, so coming back or pulling
            // to refresh tries that server again.
            if failed.isEmpty {
                guard gate.finish(key, current: loadKey) else { return }
            }
            sessions = opened
            connectFailures = failed
            error = nil
            // A newly reachable server rebuilds the list; the same servers keep it.
            shownKey = ShownServers(key: key, connected: opened.map(\.id))
        }
    }
}
