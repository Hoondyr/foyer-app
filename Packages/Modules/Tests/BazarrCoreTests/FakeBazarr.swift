import Core
import Foundation
@testable import BazarrCore

/// A scriptable BazarrServicing that records calls. `failure` makes every call throw;
/// `hold` keeps the next read open until `release()`.
actor FakeBazarr: BazarrServicing {
    var movieState: BazarrSubtitleState?
    var episodeList: [BazarrEpisodeState] = []
    var seriesProfile: Int?
    var profileList: [BazarrProfile] = []
    var results: [BazarrProviderResult] = []
    var failure: APIError?
    var writeFailure: APIError?
    var profilesFailure: APIError?
    /// Languages a search "finds": they move from missing to subtitles.
    var findable: Set<String> = []
    var hold = false
    /// Jobs Bazarr reports as pending or running.
    var busy = 0
    /// Episodes whose search times out.
    var timeoutEpisodes: Set<Int> = []
    private var held: CheckedContinuation<Void, Never>?
    private(set) var calls: [String] = []

    func set(movie: BazarrSubtitleState?) { movieState = movie }
    func set(episodes: [BazarrEpisodeState]) { episodeList = episodes }
    func set(seriesProfile: Int?) { self.seriesProfile = seriesProfile }
    func set(profiles: [BazarrProfile]) { profileList = profiles }
    func set(failure: APIError?) { self.failure = failure }
    func set(writeFailure: APIError?) { self.writeFailure = writeFailure }
    func set(profilesFailure: APIError?) { self.profilesFailure = profilesFailure }
    func set(findable: Set<String>) { self.findable = findable }
    func set(hold: Bool) { self.hold = hold }
    func set(busy: Int) { self.busy = busy }
    func set(timeoutEpisodes: Set<Int>) { self.timeoutEpisodes = timeoutEpisodes }
    var isHolding: Bool { held != nil }
    func release() { hold = false; held?.resume(); held = nil }

    private func read(_ call: String) async throws(APIError) {
        calls.append(call)
        if hold { await withCheckedContinuation { held = $0 } }
        if let failure { throw failure }
    }

    private func write(_ call: String) throws(APIError) {
        calls.append(call)
        if let writeFailure { throw writeFailure }
    }

    private func find(_ language: BazarrLanguage, in state: inout BazarrSubtitleState) {
        guard findable.contains(language.code2), let index = state.missing.firstIndex(of: language) else { return }
        state.missing.remove(at: index)
        state.subtitles.append(BazarrSubtitle(name: language.name, code2: language.code2, forced: language.forced, hi: language.hi, path: "/x.\(language.code2).srt"))
    }

    private func find(_ language: BazarrLanguage, episode id: Int) {
        guard let index = episodeList.firstIndex(where: { $0.id == id }) else { return }
        find(language, in: &episodeList[index].state)
    }

    func status() async throws(APIError) -> String { try await read("status"); return "1.5.1" }
    func movie(radarrID: Int) async throws(APIError) -> BazarrSubtitleState? { try await read("movie/\(radarrID)"); return movieState }
    func episodes(seriesID: Int) async throws(APIError) -> [BazarrEpisodeState] { try await read("episodes/\(seriesID)"); return episodeList }
    func episode(id: Int) async throws(APIError) -> BazarrEpisodeState? {
        try await read("episode/\(id)")
        return episodeList.first { $0.id == id }
    }
    func seriesProfileID(seriesID: Int) async throws(APIError) -> Int? { try await read("series-profile/\(seriesID)"); return seriesProfile }

    func search(_ item: BazarrItem, language: BazarrLanguage) async throws(APIError) {
        try write("search/\(item)/\(language.tag)")
        switch item {
        case .movie: if var state = movieState { find(language, in: &state); movieState = state }
        case let .episode(_, id): find(language, episode: id)
        }
    }
    func searchMissing(_ item: BazarrItem) async throws(APIError) {
        try write("search-missing/\(item)")
        if case let .episode(_, id) = item, timeoutEpisodes.contains(id) { throw .timedOut }
        switch item {
        case .movie:
            if var state = movieState { for language in state.missing { find(language, in: &state) }; movieState = state }
        case let .episode(_, id):
            for language in episodeList.first(where: { $0.id == id })?.state.missing ?? [] { find(language, episode: id) }
        }
    }
    func searchMissing(seriesID: Int) async throws(APIError) { try write("search-missing-series/\(seriesID)") }
    func searchAllWanted(movies: Bool) async throws(APIError) { try write("search-wanted/\(movies)") }
    func providers(for item: BazarrItem) async throws(APIError) -> [BazarrProviderResult] { try await read("providers/\(item)"); return results }
    func download(_ result: BazarrProviderResult, for item: BazarrItem) async throws(APIError) { try write("download/\(result.subtitle)") }
    func delete(_ subtitle: BazarrSubtitle, of item: BazarrItem) async throws(APIError) {
        try write("delete/\(subtitle.code2)")
        if var state = movieState { state.subtitles.removeAll { $0 == subtitle }; movieState = state }
    }
    func sync(_ subtitle: BazarrSubtitle, of item: BazarrItem) async throws(APIError) { try write("sync/\(subtitle.code2)") }
    func busyJobs() async throws(APIError) -> Int { busy }
    func profiles() async throws(APIError) -> [BazarrProfile] {
        try await read("profiles")
        if let profilesFailure { throw profilesFailure }
        return profileList
    }
    func setProfile(_ id: Int?, for item: BazarrItem) async throws(APIError) {
        try write("profile/\(id.map(String.init) ?? "none")")
        switch item {
        case .movie: if var state = movieState { state.profileID = id; movieState = state }
        case .episode: seriesProfile = id
        }
    }
    func wantedEpisodes(start: Int, length: Int) async throws(APIError) -> BazarrPage<BazarrWantedEpisode> { BazarrPage(items: [], total: 0) }
    func wantedMovies(start: Int, length: Int) async throws(APIError) -> BazarrPage<BazarrWantedMovie> { BazarrPage(items: [], total: 0) }
}

let english = BazarrLanguage(name: "English", code2: "en")
let frenchForced = BazarrLanguage(name: "French", code2: "fr", forced: true)
let englishFile = BazarrSubtitle(name: "English", code2: "en", path: "/m/a.en.srt")

func episode(_ id: Int, season: Int = 1, have: [BazarrSubtitle] = [], missing: [BazarrLanguage] = []) -> BazarrEpisodeState {
    BazarrEpisodeState(id: id, season: season, episode: id, title: nil, state: BazarrSubtitleState(subtitles: have, missing: missing, profileID: nil))
}

func waitFor(_ condition: @Sendable () async -> Bool) async {
    for _ in 0..<500 {
        if await condition() { return }
        try? await Task.sleep(for: .milliseconds(5))
    }
}
