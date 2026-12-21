import Core
import Foundation
import Testing
@testable import BazarrCore

@MainActor
@Suite struct SeriesSubtitlesModelTests {
    let fake = FakeBazarr()
    func makeModel() -> SeriesSubtitlesModel { SeriesSubtitlesModel(seriesID: 3, client: fake, polls: 3, pause: { _ in }) }

    @Test func tagsOrderHaveThenMissing() async {
        await fake.set(episodes: [episode(31, have: [englishFile, englishFile], missing: [frenchForced])])
        let model = makeModel()
        await model.load()
        #expect(model.tags(forEpisode: 31) == [EpisodeTag(text: "EN", isMissing: false), EpisodeTag(text: "FR F", isMissing: true)])
    }

    @Test func episodeWithoutDataHasNoTags() async {
        await fake.set(episodes: [episode(31, have: [englishFile])])
        let model = makeModel()
        await model.load()
        #expect(model.tags(forEpisode: 99).isEmpty)
    }

    @Test func failedLoadLeavesNoTags() async {
        await fake.set(episodes: [episode(31, have: [englishFile])])
        await fake.set(failure: .unreachable("x"))
        let model = makeModel()
        await model.load()
        #expect(model.tags(forEpisode: 31).isEmpty)
    }

    @Test func seasonFiltersAndCounts() async {
        await fake.set(episodes: [
            episode(31, season: 1, missing: [english]),
            episode(32, season: 1, have: [englishFile]),
            episode(41, season: 2, missing: [english, frenchForced]),
        ])
        let model = makeModel()
        await model.load()
        #expect(model.episodes(inSeason: 1).map(\.id) == [31, 32])
        #expect(model.episodes(inSeason: nil).count == 3)
        #expect(model.missingCount(inSeason: 1) == 1)
        #expect(model.missingCount(inSeason: nil) == 2)
    }

    @Test func seasonSearchCallsEachEpisodeWithMissing() async throws {
        await fake.set(episodes: [
            episode(31, season: 1, missing: [english]),
            episode(32, season: 1, have: [englishFile]),
            episode(41, season: 2, missing: [english]),
        ])
        let model = makeModel()
        await model.load()
        #expect(try await model.searchMissing(season: 1) == .notFound)
        let searches = await fake.calls.filter { $0.hasPrefix("search-missing") }
        #expect(searches == ["search-missing/episode(seriesID: 3, episodeID: 31)"])
        #expect(await fake.calls.last == "episodes/3")
    }

    @Test func wholeSeriesSearchUsesSeriesAction() async throws {
        await fake.set(episodes: [episode(31, missing: [english])])
        let model = makeModel()
        await model.load()
        _ = try await model.searchMissing(season: nil)
        #expect(await fake.calls.contains("search-missing-series/3"))
    }

    @Test func episodeSearchReloadsTags() async throws {
        await fake.set(episodes: [episode(31, missing: [english])])
        await fake.set(findable: ["en"])
        let model = makeModel()
        await model.load()
        #expect(try await model.searchMissing(episodeID: 31) == .found)
        #expect(model.tags(forEpisode: 31) == [EpisodeTag(text: "EN", isMissing: false)])
    }

    @Test func loadReadsSeriesProfile() async {
        await fake.set(episodes: [episode(31, have: [englishFile])])
        await fake.set(seriesProfile: 2)
        await fake.set(profiles: [BazarrProfile(id: 2, name: "EN+FR")])
        let model = makeModel()
        await model.load()
        #expect(model.profileKnown)
        #expect(model.profileID == 2)
        #expect(model.profiles == [BazarrProfile(id: 2, name: "EN+FR")])
    }

    @Test func setProfileSavesAndReloadsEpisodes() async throws {
        await fake.set(episodes: [episode(31, missing: [english])])
        await fake.set(seriesProfile: 2)
        let model = makeModel()
        await model.load()
        await fake.set(episodes: [episode(31)])
        try await model.setProfile(nil)
        #expect(await fake.calls.contains("profile/none"))
        #expect(model.profileID == nil)
        #expect(model.missingCount(inSeason: nil) == 0)
    }

    @Test func profileFailureStillShowsEpisodes() async {
        await fake.set(episodes: [episode(31, have: [englishFile])])
        await fake.set(profilesFailure: .unreachable("x"))
        let model = makeModel()
        await model.load()
        #expect(model.tags(forEpisode: 31) == [EpisodeTag(text: "EN", isMissing: false)])
    }

    @Test func tagsKeptWhileReloading() async {
        await fake.set(episodes: [episode(31, have: [englishFile])])
        let model = makeModel()
        await model.load()
        await fake.set(hold: true)
        let reloading = Task { await model.load() }
        await waitFor { await fake.isHolding }
        #expect(model.tags(forEpisode: 31) == [EpisodeTag(text: "EN", isMissing: false)])
        await fake.release()
        await reloading.value
    }

    @Test func seasonSearchContinuesAfterTimeout() async throws {
        await fake.set(episodes: [
            episode(31, season: 1, missing: [english]),
            episode(32, season: 1, missing: [english]),
        ])
        await fake.set(timeoutEpisodes: [31])
        let model = makeModel()
        await model.load()
        _ = try await model.searchMissing(season: 1)
        let searches = await fake.calls.filter { $0.hasPrefix("search-missing") }
        #expect(searches.count == 2)
    }
}
