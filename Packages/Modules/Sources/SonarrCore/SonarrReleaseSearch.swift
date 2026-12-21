import Core
import Foundation
import LibraryManagerCore

/// Interactive search for one episode.
public struct EpisodeReleaseSearch: ReleaseSearching {
    public let client: any SonarrServicing
    public let series: Series
    public let episode: Episode

    public init(client: any SonarrServicing, series: Series, episode: Episode) {
        self.client = client
        self.series = series
        self.episode = episode
    }

    public var title: String {
        let code = String(format: "S%02dE%02d", episode.seasonNumber, episode.episodeNumber)
        guard let name = episode.title, !name.isEmpty else { return code }
        return "\(code) · \(name)"
    }

    public var runtimeMinutes: Int? { series.runtime }
    public func search() async throws(APIError) -> [Release] { try await client.releases(episodeID: episode.id) }
    public func grab(_ release: Release) async throws(APIError) { try await client.grab(release) }
}

/// Interactive search for a whole season (season packs and single episodes).
public struct SeasonReleaseSearch: ReleaseSearching {
    public let client: any SonarrServicing
    public let series: Series
    public let season: Int

    public init(client: any SonarrServicing, series: Series, season: Int) {
        self.client = client
        self.series = series
        self.season = season
    }

    public var title: String { season == 0 ? "Specials" : "Season \(season)" }
    public var runtimeMinutes: Int? { series.runtime }
    public var seasonEpisodeCount: Int? {
        series.seasons.first { $0.seasonNumber == season }?.statistics?.totalEpisodeCount
    }
    public func search() async throws(APIError) -> [Release] { try await client.releases(seriesID: series.id, season: season) }
    public func grab(_ release: Release) async throws(APIError) { try await client.grab(release) }
}
