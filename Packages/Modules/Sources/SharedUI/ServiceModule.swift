import Core
import SwiftUI

/// What every module gets to talk to its servers.
public struct ServiceContext: Sendable {
    public let http: HTTPClient
    public let connections: any ConnectionProvider

    public init(http: HTTPClient, connections: any ConnectionProvider) {
        self.http = http
        self.connections = connections
    }
}

/// A module's section in the Library tab (for example "Series" or "Movies").
public struct LibrarySection: Identifiable {
    public let id: String
    public let title: String
    public let systemImage: String
    public let content: AnyView

    public init(id: String, title: String, systemImage: String, content: some View) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.content = AnyView(content)
    }
}

/// The single extension point for a service. A new service implements this in its own
/// UI target and is registered with one line in the app.
@MainActor
public protocol ServiceModule {
    var kind: ServiceKind { get }
    func librarySection(for instances: [ServiceInstance], context: ServiceContext) -> LibrarySection?
    func calendarSource(for instance: ServiceInstance, context: ServiceContext) -> (any CalendarSource)?
    func activitySource(for instance: ServiceInstance, context: ServiceContext) -> (any ActivitySource)?
    /// The server's history for Activity, or nil when the service has none.
    func historySource(for instance: ServiceInstance, context: ServiceContext) -> (any HistorySource)?
    /// Returns the server's version string when the URL and key work.
    func testConnection(baseURL: URL, apiKey: String, context: ServiceContext) async throws(APIError) -> String
    /// The detail screen for a series or movie, opened from the calendar.
    func detailView(mediaID: Int, instance: ServiceInstance, context: ServiceContext) -> AnyView?
    /// The manual import sheet for a download in Activity, or nil when the service has none.
    func manualImportView(
        for item: ActivityItem, instance: ServiceInstance, context: ServiceContext,
        onImported: @escaping @MainActor () -> Void
    ) -> AnyView?

    // Add-on hooks: a server linked to another kind's server (Bazarr → Sonarr, Radarr) adds
    // parts to that kind's screens. `instance` is the add-on's own server, not the host.
    /// A section for a movie's detail screen, placed below Files.
    func movieSection(movieID: Int, instance: ServiceInstance, context: ServiceContext) -> AnyView?
    /// Parts for one series' screen.
    func seriesAddOn(seriesID: Int, instance: ServiceInstance, context: ServiceContext) -> (any SeriesAddOn)?
    /// Lists next to Missing in the host's Library section. `destination` is the host's own
    /// detail screen for an item, so a row can open it without knowing the host's routes.
    func extraLists(
        instance: ServiceInstance, hostKind: String, context: ServiceContext,
        destination: @escaping @MainActor (MediaRef) -> AnyView
    ) -> [ExtraList]

    /// Extra sections for this kind's server editor (Lidarr: the Deezer art switch).
    @MainActor func serverSettings() -> AnyView?
    /// For an `.sshKey` kind: the form's key section, bound to the saved secret (the key's id).
    @MainActor func signInSection(secret: Binding<String>) -> AnyView?
    /// Rows this module adds to Settings, such as SSH Keys.
    @MainActor func settingsLinks() -> [SettingsLink]
    /// Shown above the tab bar on every screen, such as the open terminal sessions button.
    @MainActor func appOverlay() -> AnyView?

    // Machine hooks (Beszel, Portainer, SSH).
    /// The server's machines for Home, or nil when the kind has none.
    func machineSource(for instance: ServiceInstance, context: ServiceContext) -> (any MachineSource)?
    /// The screen a machine's card opens.
    @MainActor func machineScreen(for machine: MachineSummary, instance: ServiceInstance, context: ServiceContext) -> AnyView?
    /// Tiles this module adds to the machine screen for a machine of its own: on its own
    /// screen, and on another module's screen when joined to that card (Portainer's
    /// Containers and Stacks on a Beszel machine).
    @MainActor func machineTiles(for machine: MachineSummary, instance: ServiceInstance, context: ServiceContext) -> [MachineTile]
    /// Live CPU, RAM and temperature for one of this kind's machines while Home is
    /// on screen (SSH reads them every 3 seconds). The stream ends when the task reading it is
    /// cancelled. `address` gives the address the app uses now (the fallback when away).
    @MainActor func liveMetrics(for instance: ServiceInstance, address: @escaping @Sendable @MainActor () -> URL) -> AsyncStream<LiveReading>?
    /// Actions in the machine screen's More menu, such as SSH's Reboot and Shut Down. Each asks
    /// first, then opens its screen (a terminal running `sudo`).
    @MainActor func machineActions(for machine: MachineSummary, instance: ServiceInstance, context: ServiceContext) -> [MachineAction]
    /// Long-press entries on a machine card, such as Containers.
    @MainActor func machineShortcuts(for machine: MachineSummary, instance: ServiceInstance, context: ServiceContext) -> [MachineShortcut]
    /// The lines a machine's own screen shows under its name (uptime, OS, CPU), for Home's
    /// machine card when there's only one machine. Nil when the kind has none.
    @MainActor func machineCardDetails(for machine: MachineSummary, instance: ServiceInstance, context: ServiceContext) -> AnyView?

    /// Version, update and health warnings for Home's Status and Warnings cards, or nil when the
    /// kind can't tell (the row then shows reachability only).
    func statusSource(for instance: ServiceInstance, context: ServiceContext) -> (any ServiceStatusSource)?

    /// Cards this module adds to Home (later: Tracearr's Now Playing), given every enabled
    /// server of its kind. Each card states its slot; see `HomeCard`.
    @MainActor func homeCards(for instances: [ServiceInstance], context: ServiceContext) -> [HomeCard]

    /// Switches this module adds to Activity, given every enabled server of its kind; see
    /// `ActivitySegment`.
    @MainActor func activitySegments(for instances: [ServiceInstance], context: ServiceContext) -> [ActivitySegment]

    /// Buttons this module adds to Home's top bar, before More, given every enabled server of
    /// its kind (Seerr's Discover). Each pushes a `HomeRoute` that one of its cards resolves.
    @MainActor func homeActions(for instances: [ServiceInstance], context: ServiceContext) -> [HomeAction]

    /// The app screen a health warning opens on Home instead of its web UI page (Prowlarr's
    /// indexer warnings open the Prowlarr screen), or nil for the web UI.
    @MainActor func warningRoute(for warning: HealthWarning, instance: ServiceInstance) -> HomeRoute?

    // Notifications.
    /// Notification kinds this module adds to Settings › Notifications (Seerr's New Request).
    var alertKinds: [AlertKind] { get }
    /// Feeds of things to notify about, given every enabled server of its kind; checked every
    /// 60 seconds while Foyer is open and at each background refresh. Each feed's kind must
    /// be one of `alertKinds`.
    @MainActor func alertFeeds(for instances: [ServiceInstance], context: ServiceContext) -> [AlertFeed]
}

extension ServiceModule {
    public func historySource(for instance: ServiceInstance, context: ServiceContext) -> (any HistorySource)? { nil }

    public func detailView(mediaID: Int, instance: ServiceInstance, context: ServiceContext) -> AnyView? { nil }

    public func manualImportView(
        for item: ActivityItem, instance: ServiceInstance, context: ServiceContext,
        onImported: @escaping @MainActor () -> Void
    ) -> AnyView? { nil }

    public func movieSection(movieID: Int, instance: ServiceInstance, context: ServiceContext) -> AnyView? { nil }

    public func seriesAddOn(seriesID: Int, instance: ServiceInstance, context: ServiceContext) -> (any SeriesAddOn)? { nil }

    public func extraLists(
        instance: ServiceInstance, hostKind: String, context: ServiceContext,
        destination: @escaping @MainActor (MediaRef) -> AnyView
    ) -> [ExtraList] { [] }

    @MainActor public func serverSettings() -> AnyView? { nil }

    @MainActor public func signInSection(secret: Binding<String>) -> AnyView? { nil }

    @MainActor public func settingsLinks() -> [SettingsLink] { [] }

    @MainActor public func appOverlay() -> AnyView? { nil }

    public func machineSource(for instance: ServiceInstance, context: ServiceContext) -> (any MachineSource)? { nil }

    @MainActor public func machineScreen(for machine: MachineSummary, instance: ServiceInstance, context: ServiceContext) -> AnyView? { nil }

    @MainActor public func machineTiles(for machine: MachineSummary, instance: ServiceInstance, context: ServiceContext) -> [MachineTile] { [] }

    @MainActor public func machineShortcuts(for machine: MachineSummary, instance: ServiceInstance, context: ServiceContext) -> [MachineShortcut] { [] }

    @MainActor public func machineCardDetails(for machine: MachineSummary, instance: ServiceInstance, context: ServiceContext) -> AnyView? { nil }

    @MainActor public func machineActions(for machine: MachineSummary, instance: ServiceInstance, context: ServiceContext) -> [MachineAction] { [] }

    @MainActor public func liveMetrics(for instance: ServiceInstance, address: @escaping @Sendable @MainActor () -> URL) -> AsyncStream<LiveReading>? { nil }

    public func statusSource(for instance: ServiceInstance, context: ServiceContext) -> (any ServiceStatusSource)? { nil }

    @MainActor public func homeCards(for instances: [ServiceInstance], context: ServiceContext) -> [HomeCard] { [] }

    @MainActor public func activitySegments(for instances: [ServiceInstance], context: ServiceContext) -> [ActivitySegment] { [] }

    @MainActor public func homeActions(for instances: [ServiceInstance], context: ServiceContext) -> [HomeAction] { [] }

    @MainActor public func warningRoute(for warning: HealthWarning, instance: ServiceInstance) -> HomeRoute? { nil }

    public var alertKinds: [AlertKind] { [] }

    @MainActor public func alertFeeds(for instances: [ServiceInstance], context: ServiceContext) -> [AlertFeed] { [] }
}

/// What a library tab reloads on: the chosen instance and the store's revision, so a new
/// API key for the same instance also gives a fresh client.
public struct InstanceLoadKey: Hashable {
    public let instance: ServiceInstance
    public let revision: Int
    /// `AppEnvironment.routeRevision(for:)`, so a switch to the fallback URL reloads too.
    public let route: Int

    public init(instance: ServiceInstance, revision: Int, route: Int = 0) {
        self.instance = instance
        self.revision = revision
        self.route = route
    }
}

/// A row in Settings that opens a module's own screen (SSH Keys).
public struct SettingsLink: Identifiable {
    public let id: String
    public let title: String
    public let systemImage: String
    public let destination: AnyView

    public init(id: String, title: String, systemImage: String, destination: AnyView) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.destination = destination
    }
}

/// A long-press entry on a machine card that opens a screen.
public struct MachineShortcut {
    public let title: String
    public let systemImage: String
    public let destination: AnyView

    public init(title: String, systemImage: String, destination: AnyView) {
        self.title = title
        self.systemImage = systemImage
        self.destination = destination
    }
}

extension EnvironmentValues {
    /// Tiles other modules add to the machine screen being shown (Portainer's Containers and Stacks).
    @Entry public var machineTiles: [MachineTile] = []
    /// The More menu's actions for the machine screen being shown (SSH's Reboot and Shut Down).
    @Entry public var machineActions: [MachineAction] = []
}
