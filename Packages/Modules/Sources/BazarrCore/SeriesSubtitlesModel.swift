import Core
import Foundation
import Observation

/// A small subtitle tag on an episode row: "EN", or a missing "FR F".
public struct EpisodeTag: Hashable, Sendable {
    public let text: String
    public let isMissing: Bool

    public init(text: String, isMissing: Bool) {
        self.text = text
        self.isMissing = isMissing
    }
}

/// Bazarr's view of one series: tags for the episode rows and the Subtitles screen.
@MainActor
@Observable
public final class SeriesSubtitlesModel {
    public private(set) var episodes: Loadable<[BazarrEpisodeState]> = .idle
    /// The series' language profile in Bazarr (nil is None: Bazarr looks for nothing).
    public private(set) var profileID: Int?
    /// False until Bazarr has answered with the profile, so a picker isn't shown as None by mistake.
    public private(set) var profileKnown = false
    public private(set) var profiles: [BazarrProfile] = []

    @ObservationIgnored public let seriesID: Int
    @ObservationIgnored public let client: any BazarrServicing
    @ObservationIgnored private let polls: Int
    @ObservationIgnored private let pause: @Sendable (Int) async -> Void

    public init(
        seriesID: Int, client: any BazarrServicing,
        polls: Int = SearchSettle.delays.count, pause: @escaping @Sendable (Int) async -> Void = SearchSettle.sleep
    ) {
        self.seriesID = seriesID
        self.client = client
        self.polls = polls
        self.pause = pause
    }

    public func load() async {
        let previous = episodes.value
        episodes = .loading(previous: previous)
        do throws(APIError) {
            episodes = .loaded(try await client.episodes(seriesID: seriesID))
        } catch .cancelled {
            episodes = .restoring(previous)
            return
        } catch {
            episodes = .failed(error, previous: previous)
            return
        }
        await loadProfile()
    }

    /// Best effort: without an answer the picker stays hidden, the episodes still show.
    private func loadProfile() async {
        do throws(APIError) {
            profileID = try await client.seriesProfileID(seriesID: seriesID)
            profileKnown = true
        } catch {}
        if profiles.isEmpty, let list = try? await client.profiles() { profiles = list }
    }

    /// Sets the series' language profile and reloads, since Bazarr recounts what's missing.
    public func setProfile(_ id: Int?) async throws(APIError) {
        // The client sets a profile on the episode's series; the episode id isn't used.
        try await client.setProfile(id, for: .episode(seriesID: seriesID, episodeID: 0))
        profileID = id
        try await refresh()
    }

    /// Have-tags first, then missing ones, each text once. Empty when Bazarr didn't answer.
    public func tags(forEpisode id: Int) -> [EpisodeTag] {
        // The last answer stays while a reload runs, so tags don't blink.
        guard let state = episodes.value?.first(where: { $0.id == id })?.state else { return [] }
        var seen = Set<String>()
        let have = state.subtitles.map(\.tag).filter { seen.insert($0).inserted }.map { EpisodeTag(text: $0, isMissing: false) }
        let missing = state.missing.map(\.tag).filter { seen.insert($0).inserted }.map { EpisodeTag(text: $0, isMissing: true) }
        return have + missing
    }

    /// Episodes of one season, or all of them for nil, in season and episode order.
    public func episodes(inSeason season: Int?) -> [BazarrEpisodeState] {
        (episodes.value ?? [])
            .filter { season == nil || $0.season == season }
            .sorted { ($0.season, $0.episode) < ($1.season, $1.episode) }
    }

    /// Episodes with at least one missing language.
    public func missingCount(inSeason season: Int?) -> Int {
        episodes(inSeason: season).filter { !$0.state.missing.isEmpty }.count
    }

    /// Whole series (nil) uses Bazarr's series search; a season searches each episode with gaps.
    public func searchMissing(season: Int?) async throws(APIError) -> SearchOutcome {
        let before = missingCount(inSeason: season)
        var timedOut = false
        if let season {
            for episode in episodes(inSeason: season) where !episode.state.missing.isEmpty {
                // One slow episode mustn't drop the rest of the season.
                do throws(APIError) {
                    try await client.searchMissing(.episode(seriesID: seriesID, episodeID: episode.id))
                } catch .timedOut {
                    timedOut = true
                }
            }
        } else {
            try await client.searchMissing(seriesID: seriesID)
        }
        let result = try await settle { [self] in missingCount(inSeason: season) == 0 }
        if result == .done || missingCount(inSeason: season) < before { return .found }
        return result == .queueIdle && !timedOut ? .notFound : .stillSearching
    }

    public func searchMissing(episodeID: Int) async throws(APIError) -> SearchOutcome {
        let before = missing(episodeID)
        try await client.searchMissing(.episode(seriesID: seriesID, episodeID: episodeID))
        let result = try await settle { [self] in missing(episodeID) == 0 }
        if result == .done || missing(episodeID) < before { return .found }
        return result == .queueIdle ? .notFound : .stillSearching
    }

    private func missing(_ episodeID: Int) -> Int {
        episodes.value?.first { $0.id == episodeID }?.state.missing.count ?? 0
    }

    /// Reloads after each pause until `isDone` holds, Bazarr's queue is empty, or the polls run out.
    private func settle(_ isDone: @escaping () -> Bool) async throws(APIError) -> SearchSettle.Result {
        try await SearchSettle.wait(polls: polls, pause: pause, isDone: { () async throws(APIError) -> Bool in
            try await refresh()
            return isDone()
        }, isIdle: { () async throws(APIError) -> Bool in
            try await client.busyJobs() == 0
        })
    }

    /// A reload that reports its failure (the last answer stays shown).
    private func refresh() async throws(APIError) {
        let previous = episodes.value
        do throws(APIError) {
            episodes = .loaded(try await client.episodes(seriesID: seriesID))
        } catch {
            if error != .cancelled { episodes = .failed(error, previous: previous) }
            throw error
        }
    }
}
