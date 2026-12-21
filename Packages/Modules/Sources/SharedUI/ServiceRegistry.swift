import Core
import SwiftUI

/// The modules the app was built with, in registration order.
@MainActor
public final class ServiceRegistry {
    private let modules: [any ServiceModule]

    public init(modules: [any ServiceModule]) {
        self.modules = modules
    }

    public var kinds: [ServiceKind] { modules.map(\.kind) }

    /// Every module's Settings rows (SSH Keys), in registration order.
    public var settingsLinks: [SettingsLink] { modules.flatMap { $0.settingsLinks() } }

    /// Every module's app-wide overlay (the terminal sessions button).
    public var appOverlays: [AnyView] { modules.compactMap { $0.appOverlay() } }

    /// Every module's Home cards, each module given its own kind's servers; modules with none are skipped.
    public func homeCards(instances: [ServiceInstance], context: ServiceContext) -> [HomeCard] {
        modules.flatMap { module -> [HomeCard] in
            let mine = instances.filter { $0.kindID == module.kind.id }
            return mine.isEmpty ? [] : module.homeCards(for: mine, context: context)
        }
    }

    /// Every module's Home top-bar buttons, given its own kind's servers, in registration order.
    public func homeActions(instances: [ServiceInstance], context: ServiceContext) -> [HomeAction] {
        modules.flatMap { module -> [HomeAction] in
            let mine = instances.filter { $0.kindID == module.kind.id }
            return mine.isEmpty ? [] : module.homeActions(for: mine, context: context)
        }
    }

    /// Every module's Activity switches, given its own kind's servers, by order.
    public func activitySegments(instances: [ServiceInstance], context: ServiceContext) -> [ActivitySegment] {
        modules.flatMap { module -> [ActivitySegment] in
            let mine = instances.filter { $0.kindID == module.kind.id }
            return mine.isEmpty ? [] : module.activitySegments(for: mine, context: context)
        }
        .sorted { $0.order < $1.order }
    }

    /// Every module's notification kinds, in registration order.
    public var alertKinds: [AlertKind] { modules.flatMap { $0.alertKinds } }

    /// Every module's notification feeds, each module given its own kind's servers.
    public func alertFeeds(instances: [ServiceInstance], context: ServiceContext) -> [AlertFeed] {
        modules.flatMap { module -> [AlertFeed] in
            let mine = instances.filter { $0.kindID == module.kind.id }
            return mine.isEmpty ? [] : module.alertFeeds(for: mine, context: context)
        }
    }

    public func module(for kindID: String) -> (any ServiceModule)? {
        modules.first { $0.kind.id == kindID }
    }
}
