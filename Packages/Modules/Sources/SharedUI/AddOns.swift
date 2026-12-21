import Core
import SwiftUI

/// A server that adds to another kind's screens (Bazarr's subtitles on Sonarr and Radarr),
/// with the module that draws its parts.
public struct AddOn: Identifiable {
    public let instance: ServiceInstance
    public let module: any ServiceModule
    public var id: UUID { instance.id }

    public init(instance: ServiceInstance, module: any ServiceModule) {
        self.instance = instance
        self.module = module
    }
}

/// An add-on's parts on one series' screen: tags on episode rows, an episode sheet and a
/// series screen. Implementations are `@Observable`, so tags appear when they load.
@MainActor
public protocol SeriesAddOn: AnyObject {
    /// The menu name, for example "Subtitles".
    var title: String { get }
    var systemImage: String { get }
    func load() async
    func tags(forEpisode id: Int) -> [EpisodeTagView.Tag]
    func episodeSheet(episodeID: Int, title: String) -> AnyView
    /// The add-on's screen for the whole series (nil) or one season.
    func seriesScreen(season: Int?) -> AnyView
}

/// An extra list next to Missing in a Library section, for example "Missing Subtitles".
public struct ExtraList: Identifiable {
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

/// An item an add-on's list opens in the host section.
public enum MediaRef: Hashable, Sendable {
    case movie(Int)
    case series(Int)
}

/// Small capsules under an episode: grey for what's there, red with an X for what's missing.
public struct EpisodeTagView: View {
    public struct Tag: Hashable, Sendable {
        public let text: String
        public let isMissing: Bool

        public init(text: String, isMissing: Bool) {
            self.text = text
            self.isMissing = isMissing
        }
    }

    let tags: [Tag]

    public init(tags: [Tag]) {
        self.tags = tags
    }

    public var body: some View {
        HStack(spacing: 4) {
            ForEach(tags, id: \.self) { tag in
                HStack(spacing: 2) {
                    if tag.isMissing { Image(systemName: "xmark").imageScale(.small) }
                    Text(tag.text)
                }
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .foregroundStyle(tag.isMissing ? Color.red : Color.secondary)
                .background(Capsule().fill((tag.isMissing ? Color.red : Color.secondary).opacity(0.15)))
                .accessibilityLabel(tag.isMissing ? "\(tag.text) missing" : tag.text)
            }
        }
    }
}

public enum InstanceLinks {
    /// For a new add-on server: each linked kind's only enabled server, or nothing when there are several.
    public static func defaults(for kind: ServiceKind, among instances: [ServiceInstance]) -> [String: UUID] {
        var picked: [String: UUID] = [:]
        for kindID in kind.links {
            let servers = instances.filter { $0.kindID == kindID && $0.isEnabled }
            if servers.count == 1 { picked[kindID] = servers[0].id }
        }
        return picked
    }
}

extension AppEnvironment {
    /// Enabled add-on servers linked to `host`, one per kind (the first saved wins).
    public func addOns(for host: ServiceInstance) -> [AddOn] {
        var seen = Set<String>()
        return instances.instances.compactMap { instance in
            guard instance.isEnabled, instance.links?[host.kindID] == host.id,
                  let module = registry.module(for: instance.kindID),
                  seen.insert(instance.kindID).inserted else { return nil }
            return AddOn(instance: instance, module: module)
        }
    }
}
