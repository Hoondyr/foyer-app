import Core
import Observation
import SwiftUI

/// A square on the machine screen that opens one of the machine's screens (Charts,
/// Containers, Stacks, and later Images, Updates, Terminal and the rest).
public struct MachineTile: Identifiable {
    /// Where a tile sits: the same kinds of tile land in the same place on every machine.
    public enum Order: Int, Comparable, Sendable {
        case charts = 0, containers = 10, stacks = 20, images = 30, updates = 40
        case terminal = 50, tools = 60, snippets = 70, media = 80, other = 90

        public static func < (a: Order, b: Order) -> Bool { a.rawValue < b.rawValue }
    }

    public let id: String
    /// The same on every machine ("containers"), for the user's tile layout.
    public let key: String
    public let title: String
    public let systemImage: String
    /// A count or short value under the title.
    public let badge: String?
    /// Shown in red with an X, such as a failed container.
    public let troubled: Bool
    public let order: Order
    public let destination: AnyView
    /// Drawn in the tile's top corner, such as the Terminal tile's red count of open sessions.
    public let accessory: AnyView?
    /// Extra items at the end of the tile's long-press menu, such as Close Session (destructive, so last).
    public let menu: AnyView?
    /// Asked on tap: a view to show as a sheet first (the Terminal tile's picker when there's a
    /// choice), or nil to open `destination` straight away. The view calls `open` to push a screen.
    public let chooser: (@MainActor (_ open: @escaping @MainActor (AnyView) -> Void) -> AnyView?)?

    public init(id: String, key: String? = nil, title: String, systemImage: String, badge: String? = nil, troubled: Bool = false,
                order: Order, destination: AnyView, accessory: AnyView? = nil, menu: AnyView? = nil,
                chooser: (@MainActor (_ open: @escaping @MainActor (AnyView) -> Void) -> AnyView?)? = nil) {
        self.id = id
        self.key = key ?? title.lowercased()
        self.title = title
        self.systemImage = systemImage
        self.badge = badge
        self.troubled = troubled
        self.order = order
        self.destination = destination
        self.accessory = accessory
        self.menu = menu
        self.chooser = chooser
    }

    public static func arranged(_ tiles: [MachineTile]) -> [MachineTile] {
        tiles.sorted { a, b in
            a.order != b.order ? a.order < b.order : a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
        }
    }
}

/// The tile layout for every machine screen, saved in UserDefaults.
@MainActor
@Observable
public final class TileLayoutStore {
    public static let shared = TileLayoutStore()

    public private(set) var layout: TileLayout
    @ObservationIgnored private let defaults: UserDefaults
    private static let key = "servers.tileLayout"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        layout = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(TileLayout.self, from: $0) } ?? TileLayout()
    }

    public func update(_ change: (inout TileLayout) -> Void) {
        change(&layout)
        if let data = try? JSONEncoder().encode(layout) { defaults.set(data, forKey: Self.key) }
    }

    /// The tiles in the user's order, split into shown and hidden.
    public func arrange(_ tiles: [MachineTile]) -> (shown: [MachineTile], hidden: [MachineTile]) {
        let arranged = MachineTile.arranged(tiles)
        let byKey = Dictionary(arranged.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        let keys = arranged.map(\.key).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        let result = layout.arrange(keys: keys)
        return (result.shown.compactMap { byKey[$0] }, result.hidden.compactMap { byKey[$0] })
    }
}
