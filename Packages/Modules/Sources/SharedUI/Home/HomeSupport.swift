import Core
import Observation
import SwiftUI

extension EnvironmentValues {
    /// Switches the app's tab ("home", "library", "calendar", "activity", "settings"); set by the app.
    @Entry public var selectTab: @MainActor (String) -> Void = { _ in }
    /// Bumped when Home is tapped while shown, so it goes back to the top.
    @Entry public var homePopToRoot = 0
    /// For a module's Home card: adds its reload to Home's pull to refresh, under the card's id.
    /// Set by `HomeScreen` on its cards; does nothing elsewhere.
    @Entry public var homeRegisterRefresh: @MainActor (String, @escaping @MainActor () async -> Void) -> Void = { _, _ in }
    /// For a module's Home card: the servers its last load couldn't reach (empty when all
    /// answered), shown once in Home's failure banner, under the card's id.
    @Entry public var homeReportFailures: @MainActor (String, [ServerFailure]) -> Void = { _, _ in }
    /// For a module's Home card: pushes one of its screens (`HomeCard.opening`) in Home's stack,
    /// so tapping the Home tab again pops it like Home's own screens.
    @Entry public var homePush: @MainActor (HomeRoute) -> Void = { _ in }
}

/// A screen a module's Home card opens: the card's id and the card's own name for the screen.
public struct HomeRoute: Hashable, Sendable {
    public let card: String
    public let screen: String

    public init(card: String, screen: String) {
        self.card = card
        self.screen = screen
    }
}

/// A button a module adds to Home's top bar: an icon that pushes one of its card's screens.
public struct HomeAction: Identifiable {
    public let id: String
    public let title: String
    public let systemImage: String
    public let route: HomeRoute

    public init(id: String, title: String, systemImage: String, route: HomeRoute) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.route = route
    }
}

extension String {
    /// Module card ids are namespaced by kind ("prowlarr.indexers"); built-in ones aren't.
    var isModuleCardID: Bool { contains(".") }
}

/// A card's title row: the title, and See All when the card has a full screen elsewhere.
struct HomeSectionHeader: View {
    let title: String
    var seeAll: (() -> Void)?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.headline)
            Spacer()
            if let seeAll {
                Button("See All", action: seeAll)
                    .buttonStyle(.borderless)
                    .font(.subheadline)
            }
        }
    }
}

/// Lets pull to refresh reload every card on Home at once.
@MainActor
final class HomeRefresher {
    private var actions: [String: @MainActor () async -> Void] = [:]

    func register(_ id: String, _ action: @escaping @MainActor () async -> Void) {
        actions[id] = action
    }

    /// Drops module cards that are gone (their servers were removed).
    func retain(_ cards: Set<String>) {
        actions = actions.filter { !$0.key.isModuleCardID || cards.contains($0.key) }
    }

    func refreshAll() async {
        // Started together so one slow server doesn't hold up the other cards.
        let running = actions.values.map { action in Task { await action() } }
        for task in running { await task.value }
    }
}

/// The servers that didn't answer, from every card, shown once at the top of Home.
@MainActor
@Observable
final class HomeFailures {
    private var byCard: [String: [ServerFailure]] = [:]

    /// Drops module cards that are gone, so their servers leave the banner.
    func retain(_ cards: Set<String>) {
        let kept = byCard.filter { !$0.key.isModuleCardID || cards.contains($0.key) }
        if kept.count != byCard.count { byCard = kept }
    }

    func report(_ card: String, _ failures: [ServerFailure]) {
        if byCard[card] != failures { byCard[card] = failures }
    }

    func report(_ card: String, sources failures: [SourceFailure]) {
        report(card, failures.map { ServerFailure(server: ServerTag(id: $0.instance.id, name: $0.instance.name), error: $0.error) })
    }

    /// Each server once, in the order the cards reported them.
    var all: [ServerFailure] {
        var seen = Set<UUID>()
        return byCard.keys.sorted().flatMap { byCard[$0] ?? [] }.filter { seen.insert($0.server.id).inserted }
    }
}

/// The drives the user turned off on the Storage card, saved as JSON.
struct HiddenDrives: RawRepresentable, Hashable {
    var ids: Set<String> = []

    init() {}

    init?(rawValue: String) {
        guard let saved = try? JSONDecoder().decode(Set<String>.self, from: Data(rawValue.utf8)) else { return nil }
        ids = saved
    }

    var rawValue: String {
        guard let data = try? JSONEncoder().encode(ids) else { return "[]" }
        return String(decoding: data, as: UTF8.self)
    }
}
