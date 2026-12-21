import Core
import Foundation
import Observation

/// What the Subtitles card shows for one movie or episode.
public enum SubtitleCardContent: Hashable, Sendable {
    /// Bazarr hasn't picked the item up from Sonarr or Radarr yet.
    case notInBazarr
    case ready(BazarrSubtitleState)

    public var state: BazarrSubtitleState? {
        if case let .ready(state) = self { return state }
        return nil
    }
}

/// The Subtitles card for one movie or episode: what's there, what's missing, and its actions.
@MainActor
@Observable
public final class SubtitleCardModel {
    public private(set) var content: Loadable<SubtitleCardContent> = .idle
    public private(set) var profiles: [BazarrProfile] = []

    @ObservationIgnored public let item: BazarrItem
    @ObservationIgnored private let client: any BazarrServicing
    @ObservationIgnored private let polls: Int
    @ObservationIgnored private let pause: @Sendable (Int) async -> Void

    public init(
        item: BazarrItem, client: any BazarrServicing,
        polls: Int = SearchSettle.delays.count, pause: @escaping @Sendable (Int) async -> Void = SearchSettle.sleep
    ) {
        self.item = item
        self.client = client
        self.polls = polls
        self.pause = pause
    }

    public func load() async {
        let previous = content.value
        content = .loading(previous: previous)
        do throws(APIError) {
            let next = try await fetch()
            content = .loaded(next)
        } catch .cancelled {
            // Leaving the screen cancels the load: not a failure.
            content = .restoring(previous)
            return
        } catch {
            content = .failed(error, previous: previous)
            return
        }
        // Profiles only fill the picker; Bazarr's card works without them.
        if let list = try? await client.profiles() { profiles = list }
    }

    /// Searches one language, then follows Bazarr's queued search until the language arrives,
    /// the queue empties, or the app stops waiting.
    public func search(_ language: BazarrLanguage) async throws(APIError) -> SearchOutcome {
        try await client.search(item, language: language)
        let result = try await settle { [self] in content.value?.state?.missing.contains(language) == false }
        switch result {
        case .done: return .found
        case .queueIdle: return .notFound
        case .gaveUp: return .stillSearching
        }
    }

    /// Searches every missing language and follows it the same way. Found when at least one arrived.
    public func searchMissing() async throws(APIError) -> SearchOutcome {
        let before = content.value?.state?.missing.count ?? 0
        try await client.searchMissing(item)
        let result = try await settle { [self] in content.value?.state?.missing.isEmpty == true }
        let now = content.value?.state?.missing.count ?? 0
        if result == .done || now < before { return .found }
        return result == .queueIdle ? .notFound : .stillSearching
    }

    public func delete(_ subtitle: BazarrSubtitle) async throws(APIError) {
        // Bazarr can't delete or sync a subtitle that lives inside the video file.
        guard !subtitle.isEmbedded else { throw .notFound }
        try await client.delete(subtitle, of: item)
        try await reload()
    }

    public func sync(_ subtitle: BazarrSubtitle) async throws(APIError) {
        guard !subtitle.isEmbedded else { throw .notFound }
        try await client.sync(subtitle, of: item)
    }

    public func setProfile(_ id: Int?) async throws(APIError) {
        try await client.setProfile(id, for: item)
        try await reload()
    }

    public func providers() async throws(APIError) -> [BazarrProviderResult] {
        try await client.providers(for: item)
    }

    public func download(_ result: BazarrProviderResult) async throws(APIError) {
        try await client.download(result, for: item)
        // Bazarr queues the download: reload until its queue is empty.
        _ = try await settle { false }
    }

    /// Reloads after each pause until `isDone` holds, Bazarr's queue is empty, or the polls run out.
    private func settle(_ isDone: @escaping () -> Bool) async throws(APIError) -> SearchSettle.Result {
        try await SearchSettle.wait(polls: polls, pause: pause, isDone: { () async throws(APIError) -> Bool in
            try await reload()
            return isDone()
        }, isIdle: { () async throws(APIError) -> Bool in
            try await client.busyJobs() == 0
        })
    }

    /// A reload after a change: a failure here is reported, but the old value stays shown.
    private func reload() async throws(APIError) {
        let previous = content.value
        do throws(APIError) {
            content = .loaded(try await fetch())
        } catch {
            if error != .cancelled { content = .failed(error, previous: previous) }
            throw error
        }
    }

    private func fetch() async throws(APIError) -> SubtitleCardContent {
        switch item {
        case let .movie(radarrID):
            guard let state = try await client.movie(radarrID: radarrID) else { return .notInBazarr }
            return .ready(state)
        case let .episode(seriesID, episodeID):
            guard var state = try await client.episode(id: episodeID)?.state else { return .notInBazarr }
            state.profileID = try await client.seriesProfileID(seriesID: seriesID)
            return .ready(state)
        }
    }
}
