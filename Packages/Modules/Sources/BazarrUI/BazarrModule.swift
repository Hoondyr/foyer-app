import BazarrCore
import Core
import Foundation
import SharedUI
import SwiftUI

/// Registers Bazarr: no Library section of its own. It adds subtitles to the Sonarr and Radarr
/// servers it's linked to (a Subtitles card on movies, tags and a Subtitles screen on series,
/// and Missing Subtitles lists).
public struct BazarrModule: ServiceModule {
    public static let kind = ServiceKind(
        id: "bazarr", displayName: "Bazarr", systemImage: "captions.bubble", defaultPort: 6767,
        webLinks: webLinks, links: ["sonarr", "radarr"], probePrefix: "api/system"
    )

    static let webLinks: [WebLink] = [
        WebLink(title: "Languages", path: "settings/languages", systemImage: "globe"),
        WebLink(title: "Providers", path: "settings/providers", systemImage: "server.rack"),
        WebLink(title: "Subtitles", path: "settings/subtitles", systemImage: "captions.bubble"),
        WebLink(title: "History", path: "history/series", systemImage: "clock.arrow.circlepath"),
        WebLink(title: "Blacklist", path: "blacklist/series", systemImage: "hand.raised"),
        WebLink(title: "System", path: "system/status", systemImage: "gearshape"),
    ]

    public init() {}

    public var kind: ServiceKind { Self.kind }

    public func librarySection(for instances: [ServiceInstance], context: ServiceContext) -> LibrarySection? { nil }
    public func calendarSource(for instance: ServiceInstance, context: ServiceContext) -> (any CalendarSource)? { nil }
    public func activitySource(for instance: ServiceInstance, context: ServiceContext) -> (any ActivitySource)? { nil }

    public func testConnection(baseURL: URL, apiKey: String, context: ServiceContext) async throws(APIError) -> String {
        try await BazarrClient(http: context.http, connection: Connection(baseURL: baseURL, apiKey: apiKey)).status()
    }

    public func movieSection(movieID: Int, instance: ServiceInstance, context: ServiceContext) -> AnyView? {
        AnyView(SubtitlesCard(item: .movie(radarrID: movieID), client: LazyBazarrClient(instance: instance, context: context)))
    }

    public func seriesAddOn(seriesID: Int, instance: ServiceInstance, context: ServiceContext) -> (any SeriesAddOn)? {
        BazarrSeriesAddOn(seriesID: seriesID, client: LazyBazarrClient(instance: instance, context: context))
    }

    public func extraLists(
        instance: ServiceInstance, hostKind: String, context: ServiceContext,
        destination: @escaping @MainActor (MediaRef) -> AnyView
    ) -> [ExtraList] {
        let movies: Bool
        switch hostKind {
        case "radarr": movies = true
        case "sonarr": movies = false
        default: return []
        }
        let client = LazyBazarrClient(instance: instance, context: context)
        return [ExtraList(
            id: "bazarr-missing-\(instance.id.uuidString)",
            title: "Missing Subtitles",
            systemImage: "captions.bubble",
            content: MissingSubtitlesScreen(title: "Missing Subtitles", movies: movies, client: client, destination: destination)
        )]
    }
}
