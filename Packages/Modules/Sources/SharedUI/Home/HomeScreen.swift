import Core
import SwiftUI

/// Where a machine card leads: its machine screen, from the module that knows it.
struct MachineRoute: Hashable {
    let machine: MachineSummary
}

/// A machine action's screen (Reboot's terminal), opened after the card's menu asked first.
struct ActionRoute: Hashable {
    let card: MachineSummary
    let id: String
}

/// A long-press shortcut's screen (Containers), found again by title from the card's machines.
struct ShortcutRoute: Hashable {
    let card: MachineSummary
    let title: String
}

/// Home: one scrolling page of cards (Upcoming, Recently Added, Downloading, Storage, Machines, Warnings,
/// Quick Links, Status, and any a module adds), in the user's order from Edit Home.
/// With exactly one machine, that machine's screen is shown with the other cards above and
/// below its tiles. Machines refresh every 30 seconds
/// while on screen; live SSH numbers run only while Home shows and the app is active.
public struct HomeScreen: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.homePopToRoot) private var popToRoot
    @Binding private var downloadingCount: Int
    @State private var model = MachinesModel(sources: [])
    @State private var loadedFor: [InstanceLoadKey]?
    @State private var path = NavigationPath()
    @AppStorage("servers.cardDisks") private var diskChoices = CardDiskChoices()
    @AppStorage("servers.machineLinks") private var machineLinks = MachineLinks()
    /// The one-machine card's gauges and whether it shows its tile shortcuts.
    @AppStorage("home.heroGauges") private var heroGauges = HeroGauges()
    @AppStorage("home.heroShowsTiles") private var heroShowsTiles = true
    @State private var refresher = HomeRefresher()
    @State private var failures = HomeFailures()
    @State private var overview = OverviewHost()
    @State private var upcoming = UpcomingHost()
    @State private var recent = RecentHost()
    @State private var queue = QueueHost()
    @State private var layout = HomeLayoutStore.shared
    @State private var quickLinks = QuickLinksHost()
    @State private var editingHome = false
    @State private var editingTiles: MachineSummary?
    @State private var pendingAction: PendingAction?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// Home is the tab showing (pushed screens inside it count).
    @State private var onScreen = false

    public init(downloadingCount: Binding<Int> = .constant(0)) {
        _downloadingCount = downloadingCount
    }

    public var body: some View {
        NavigationStack(path: $path) {
            content
                .navigationTitle("Home")
                .toolbar { toolbar }
                .navigationDestination(for: MachineRoute.self) { route in
                    machineScreen(route.machine)
                }
                .navigationDestination(for: ShortcutRoute.self) { route in
                    shortcutScreen(route)
                }
                .navigationDestination(for: ActionRoute.self) { route in
                    if let action = actions(for: route.card).first(where: { $0.id == route.id }) {
                        action.destination
                    } else {
                        ContentUnavailableView("Server Removed", systemImage: "server.rack")
                    }
                }
                .navigationDestination(for: CalendarDestination.self) { destination in
                    calendarDetail(destination)
                }
                .navigationDestination(for: HomeRoute.self) { route in
                    if let screen = cards.first(where: { $0.id == route.card })?.destination?(route.screen) {
                        // Screens a card opened can push further screens of that card (Seerr's
                        // Discover opens a title); the stack's own environment doesn't reach here.
                        screen.environment(\.homePush) { route in path.append(route) }
                    } else {
                        ContentUnavailableView("Server Removed", systemImage: "server.rack")
                    }
                }
        }
        .sheet(isPresented: $editingHome) { EditHomeSheet(cards: cards, store: layout) }
        .sheet(item: $editingTiles) { card in EditTilesSheet(tiles: heroTiles(for: card), store: TileLayoutStore.shared) }
        .sheet(item: $quickLinks.editing) { mode in
            QuickLinkEditor(mode: mode) { saved in
                if case .add = mode { quickLinks.links.add(saved) } else { quickLinks.links.update(saved) }
            }
        }
        .task(id: reloadKey) {
            if loadedFor != reloadKey {
                model = MachinesModel(sources: sources.map { (server: ServerTag(id: $0.instance.id, name: $0.instance.name), source: $0.source) })
                loadedFor = reloadKey
            }
            refresher.register("machines") {
                await model.load()
                failures.report("machines", model.failures)
            }
            // Beszel's agents report about once a minute; every 30 seconds keeps cards fresh.
            while !Task.isCancelled {
                await model.load()
                failures.report("machines", model.failures)
                try? await Task.sleep(for: .seconds(30))
            }
        }
        .task(id: overviewKey) {
            let current = overview.model(for: overviewKey, environment: environment)
            refresher.register("overview") { await current.load() }
            // Status always loads fresh; every 30 seconds while on screen, like machines.
            while !Task.isCancelled {
                await current.load()
                try? await Task.sleep(for: .seconds(30))
            }
        }
        .task(id: overviewKey) {
            refresher.register("upcoming") { await upcoming.load(environment: environment, failures: failures) }
            await upcoming.load(environment: environment, failures: failures)
        }
        .task(id: overviewKey) {
            refresher.register("recentlyAdded") { await recent.load(environment: environment, failures: failures) }
            await recent.load(environment: environment, failures: failures)
        }
        // The queue every 5 seconds while Home shows and the app is active, as Activity polls.
        .task(id: QueueKey(servers: overviewKey, running: onScreen && scenePhase == .active)) {
            refresher.register("downloading") { await queue.load(environment: environment, failures: failures, downloadingCount: $downloadingCount) }
            guard onScreen, scenePhase == .active else { return }
            while !Task.isCancelled {
                await queue.load(environment: environment, failures: failures, downloadingCount: $downloadingCount)
                try? await Task.sleep(for: .seconds(5))
            }
        }
        .onAppear { onScreen = true }
        .onDisappear { onScreen = false }
        // Live numbers over SSH every 3 seconds, only while this tab is on screen and the app
        // is active; leaving closes the connections.
        .task(id: LiveKey(machines: sshMachines.map(\.id), running: onScreen && scenePhase == .active)) {
            guard onScreen, scenePhase == .active else { return }
            await LiveMetricsCenter.shared.run(liveStreams())
        }
        .onChange(of: popToRoot) { path = NavigationPath() }
    }

    // MARK: - Cards

    /// Every card that could show here, built-in and from modules, before the user's order.
    private var cards: [HomeCard] {
        var cards: [HomeCard] = []
        let instances = environment.enabledInstances()
        let modules = instances.compactMap { instance in environment.registry.module(for: instance.kindID).map { module in (module, instance) } }
        if modules.contains(where: { $0.0.calendarSource(for: $0.1, context: environment.context) != nil }) {
            cards.append(HomeCard(id: "upcoming", title: "Upcoming", systemImage: "calendar", slot: 100,
                                  content: UpcomingCard(host: upcoming)))
        }
        if modules.contains(where: { $0.0.historySource(for: $0.1, context: environment.context) != nil }) {
            cards.append(HomeCard(id: "recentlyAdded", title: "Recently Added", systemImage: "sparkles.rectangle.stack", slot: 150,
                                  content: RecentlyAddedCard(host: recent)))
        }
        if modules.contains(where: { $0.0.activitySource(for: $0.1, context: environment.context) != nil }) {
            cards.append(HomeCard(id: "downloading", title: "Downloading", systemImage: "arrow.down.circle", slot: 200,
                                  content: DownloadingCard(host: queue)))
        }
        if !sources.isEmpty {
            cards.append(HomeCard(id: "storage", title: "Storage", systemImage: "internaldrive", slot: 300,
                                  content: StorageCard(machines: mergedMachines)))
            cards.append(HomeCard(id: "machines", title: "Machines", systemImage: "server.rack", slot: 400,
                                  content: machinesCard))
        }
        if !instances.isEmpty {
            cards.append(HomeCard(id: "warnings", title: "Warnings", systemImage: "exclamationmark.triangle", slot: 500,
                                  content: WarningsCard(host: overview)))
        }
        cards.append(HomeCard(id: "quickLinks", title: "Quick Links", systemImage: "link", slot: 600,
                              content: QuickLinksCard(host: quickLinks)))
        if !instances.isEmpty {
            cards.append(HomeCard(id: "status", title: "Status", systemImage: "checklist", slot: 700,
                                  content: StatusCard(host: overview)))
        }
        return cards + environment.registry.homeCards(instances: instances, context: environment.context)
    }

    private var shownCards: [HomeCard] { layout.arrange(cards).shown }

    private var content: some View {
        ScrollView {
            cardStack(shownCards)
                .padding(.horizontal)
                .padding(.bottom, 24)
        }
        .refreshable { await refresher.refreshAll() }
    }

    private func cardStack(_ cards: [HomeCard]) -> some View {
        LazyVStack(alignment: .leading, spacing: 24) {
            ServerFailuresBanner(failures: failures.all)
            ForEach(cards) { $0.content }
        }
        // Drivers of shown cards, behind the stack so they run while Home shows (not lazily).
        .background {
            ForEach(cards.filter { $0.driver != nil }) { card in card.driver }
        }
        .environment(\.homeRegisterRefresh) { [refresher] id, action in refresher.register(id, action) }
        .environment(\.homeReportFailures) { [failures] id, list in failures.report(id, list) }
        .environment(\.homePush) { route in path.append(route) }
        .onChange(of: cards.map(\.id), initial: true) { _, ids in
            refresher.retain(Set(ids))
            failures.retain(Set(ids))
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ForEach(environment.registry.homeActions(instances: environment.enabledInstances(), context: environment.context)) { action in
            ToolbarItem(placement: .primaryAction) {
                Button(action.title, systemImage: action.systemImage) { path.append(action.route) }
            }
        }
        ToolbarItem(placement: .primaryAction) {
            MoreMenu {
                Button("Edit Home", systemImage: "square.grid.2x2") { editingHome = true }
            }
        }
    }

    /// The machine cards, one column on iPhone and side by side on iPad.
    @ViewBuilder private var machinesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HomeSectionHeader(title: "Machines")
            switch model.machines {
            case .idle, .loading(previous: nil):
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 24)
            case .failed(_, previous: nil):
                // The banner at the top says which server failed.
                EmptyView()
            default:
                let machines = mergedMachines
                if machines.isEmpty {
                    Text("Beszel isn't watching any systems yet.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if machines.count == 1, let only = machines.first {
                    // One machine: room for what its screen shows, plus tile shortcuts.
                    MachineHeroCard(machine: only, details: details(for: only), tiles: heroTiles(for: only),
                                    gauges: heroGauges, showsTiles: heroShowsTiles)
                        .contextMenu { menu(for: only) }
                        .confirmation(pendingAction.map { "\($0.title)?" } ?? "", for: only, pending: pendingActionCard) { card in
                            if let pending = pendingAction {
                                Button(pending.title, role: .destructive) {
                                    path.append(ActionRoute(card: card, id: pending.id))
                                }
                            }
                        } message: { _ in
                            Text(pendingAction?.message ?? "")
                        }
                } else {
                    LazyVGrid(columns: machineColumns, spacing: 12) {
                        ForEach(machines) { machine in
                            NavigationLink(value: MachineRoute(machine: machine)) {
                                MachineCard(machine: machine, disks: machine.cardDisks(chosen: diskChoices.chosen(for: machine.id)))
                            }
                            .buttonStyle(.plain)
                            .contextMenu { menu(for: machine) }
                            .confirmation(pendingAction.map { "\($0.title)?" } ?? "", for: machine, pending: pendingActionCard) { card in
                                if let pending = pendingAction {
                                    Button(pending.title, role: .destructive) {
                                        path.append(ActionRoute(card: card, id: pending.id))
                                    }
                                }
                            } message: { _ in
                                Text(pendingAction?.message ?? "")
                            }
                        }
                    }
                }
            }
        }
    }

    /// The lines a machine's own screen shows under its name, from its module (and the
    /// machines joined to its card).
    /// The card's own line under the name, from its first source that has one. The joined
    /// Portainer and SSH lines are left out to keep the card short.
    private func details(for card: MachineSummary) -> AnyView? {
        ([card] + card.joined).lazy.compactMap { part -> AnyView? in
            guard let instance = instance(for: part), let module = environment.registry.module(for: instance.kindID) else { return nil }
            return module.machineCardDetails(for: part, instance: instance, context: environment.context)
        }.first
    }

    /// Every tile the card's machines offer, for the one-machine card's shortcuts.
    private func heroTiles(for card: MachineSummary) -> [MachineTile] {
        ([card] + card.joined).flatMap { part -> [MachineTile] in
            guard let instance = instance(for: part), let module = environment.registry.module(for: instance.kindID) else { return [] }
            return module.machineTiles(for: part, instance: instance, context: environment.context)
        }
    }

    /// A machine action (Reboot, Shut Down) asked from a card's long-press menu.
    private struct PendingAction {
        let cardID: MachineID
        let id: String
        let title: String
        let message: String
    }

    /// The card whose action is being asked about, for `.confirmation`.
    private var pendingActionCard: Binding<MachineSummary?> {
        Binding(
            get: { pendingAction.flatMap { pending in mergedMachines.first { $0.id == pending.cardID } } },
            set: { if $0 == nil { pendingAction = nil } }
        )
    }

    private var machineColumns: [GridItem] {
        sizeClass == .regular ? [GridItem(.adaptive(minimum: 320), spacing: 12)] : [GridItem(.flexible())]
    }

    private var mergedMachines: [MachineSummary] {
        MachineMerge.merge(model.machines.value ?? [], links: machineLinks)
    }

    @ViewBuilder private func calendarDetail(_ destination: CalendarDestination) -> some View {
        if let instance = environment.instances.instances.first(where: { $0.id == destination.instanceID }),
           let view = environment.registry.module(for: destination.kindID)?
            .detailView(mediaID: destination.mediaID, instance: instance, context: environment.context) {
            view
        } else {
            ContentUnavailableView("Not Available", systemImage: "questionmark.circle")
        }
    }

    /// Rebuild the status board when servers are added, removed, toggled, given a new key or switch URL.
    private var overviewKey: [InstanceLoadKey] {
        environment.enabledInstances().map {
            InstanceLoadKey(instance: $0, revision: environment.instances.revision, route: environment.routeRevision(for: $0.id))
        }
    }

    private struct QueueKey: Hashable {
        let servers: [InstanceLoadKey]
        let running: Bool
    }

    private struct LiveKey: Hashable {
        let machines: [MachineID]
        let running: Bool
    }

    private var sshMachines: [MachineSummary] {
        (model.machines.value ?? []).filter { $0.role == .ssh }
    }

    private func liveStreams() -> [(id: MachineID, readings: AsyncStream<LiveReading>)] {
        let environment = environment
        return sshMachines.compactMap { machine in
            guard let instance = instance(for: machine),
                  let stream = environment.registry.module(for: instance.kindID)?
                      .liveMetrics(for: instance, address: { environment.activeRoutes[instance.id] ?? instance.baseURL })
            else { return nil }
            return (machine.id, stream)
        }
    }

    /// The only machine, when every source answered and there is exactly one card.
    private var onlyMachine: MachineSummary? {
        guard model.failures.isEmpty, let loaded = model.machines.value else { return nil }
        let machines = MachineMerge.merge(loaded, links: machineLinks)
        return machines.count == 1 ? machines.first : nil
    }

    @ViewBuilder private func menu(for machine: MachineSummary) -> some View {
        ForEach(shortcuts(for: machine), id: \.title) { shortcut in
            Button(shortcut.title, systemImage: shortcut.systemImage) {
                path.append(ShortcutRoute(card: machine, title: shortcut.title))
            }
        }
        Button("Edit Tiles", systemImage: "square.grid.2x2") { editingTiles = machine }
        if mergedMachines.count == 1 {
            // The one-machine card's own choices: up to four gauges, and its tile shortcuts.
            Menu("Gauges", systemImage: "gauge.with.dots.needle.33percent") {
                // Built from names only, never live numbers: a menu whose content changes while
                // it is open jumps back to the top.
                let options = MachineHeroCard.gaugeOptions(machine)
                let available = options.map(\.key)
                let current = { () -> HeroGauges in
                    var gauges = heroGauges
                    gauges.keep(available: available)
                    return gauges
                }()
                ForEach(options, id: \.key) { option in
                    let on = current.keys.contains(option.key)
                    Toggle(option.title, isOn: Binding(get: { on }, set: { _ in
                        var gauges = current
                        gauges.toggle(option.key)
                        heroGauges = gauges
                    }))
                    .disabled(on ? current.keys.count == 1 : !current.canAdd)
                }
            }
            // Without animation: animating the tiles in while the menu closes drew the card half
            // done for a moment.
            Toggle("Show Tiles", systemImage: "square.grid.3x2", isOn: Binding(
                get: { heroShowsTiles },
                set: { shown in
                    var transaction = Transaction()
                    transaction.disablesAnimations = true
                    withTransaction(transaction) { heroShowsTiles = shown }
                }
            ))
        }
        // The one-machine card shows no disk bars (Storage has them).
        if machine.disks.count > 1, mergedMachines.count > 1 {
            let shown = machine.cardDisks(chosen: diskChoices.chosen(for: machine.id)).map(\.name)
            Menu("Disks on Card", systemImage: "internaldrive") {
                ForEach(machine.disks, id: \.name) { disk in
                    Toggle(disk.name, isOn: Binding(
                        get: { shown.contains(disk.name) },
                        set: { _ in diskChoices.toggle(disk.name, for: machine) }
                    ))
                    .disabled(shown == [disk.name])
                }
            }
        }
        // Reboot and Shut Down ask first, then open their screen (a terminal running sudo).
        let machineActions = actions(for: machine)
        if !machineActions.isEmpty {
            Section {
                ForEach(machineActions) { action in
                    Button(action.title, systemImage: action.systemImage, role: .destructive) {
                        pendingAction = PendingAction(cardID: machine.id, id: action.id, title: action.title, message: action.confirmMessage)
                    }
                }
            }
        }
    }

    private func shortcuts(for card: MachineSummary) -> [MachineShortcut] {
        ([card] + card.joined).flatMap { part -> [MachineShortcut] in
            guard let instance = instance(for: part), let module = environment.registry.module(for: instance.kindID) else { return [] }
            return module.machineShortcuts(for: part, instance: instance, context: environment.context)
        }
    }

    @ViewBuilder private func shortcutScreen(_ route: ShortcutRoute) -> some View {
        if let shortcut = shortcuts(for: route.card).first(where: { $0.title == route.title }) {
            shortcut.destination
        } else {
            ContentUnavailableView("Server Removed", systemImage: "server.rack")
        }
    }

    @ViewBuilder private func machineScreen(_ machine: MachineSummary) -> some View {
        if let instance = instance(for: machine),
           let screen = environment.registry.module(for: instance.kindID)?.machineScreen(for: machine, instance: instance, context: environment.context) {
            screen
                .environment(\.machineTiles, tiles(for: machine))
                .environment(\.machineActions, actions(for: machine))
        } else {
            ContentUnavailableView("Server Removed", systemImage: "server.rack")
        }
    }

    /// Tiles from the machines joined to this card (Portainer's Containers and Stacks).
    private func tiles(for card: MachineSummary) -> [MachineTile] {
        card.joined.flatMap { part -> [MachineTile] in
            guard let instance = instance(for: part), let module = environment.registry.module(for: instance.kindID) else { return [] }
            return module.machineTiles(for: part, instance: instance, context: environment.context)
        }
    }

    /// More menu actions from the card and the machines joined to it (SSH's Reboot and Shut Down).
    private func actions(for card: MachineSummary) -> [MachineAction] {
        ([card] + card.joined).flatMap { part -> [MachineAction] in
            guard let instance = instance(for: part), let module = environment.registry.module(for: instance.kindID) else { return [] }
            return module.machineActions(for: part, instance: instance, context: environment.context)
        }
    }

    private func instance(for machine: MachineSummary) -> ServiceInstance? {
        environment.enabledInstances().first { $0.id == machine.id.server }
    }

    private var sources: [(instance: ServiceInstance, source: any MachineSource)] {
        environment.machineSources()
    }

    /// Rebuild when machine servers are added, removed, toggled, given a new login or switch URL.
    private var reloadKey: [InstanceLoadKey] {
        sources.map {
            InstanceLoadKey(instance: $0.instance, revision: environment.instances.revision, route: environment.routeRevision(for: $0.instance.id))
        }
    }
}


