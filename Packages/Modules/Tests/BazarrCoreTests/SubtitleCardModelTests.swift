import Core
import Foundation
import Testing
@testable import BazarrCore

@MainActor
@Suite struct SubtitleCardModelTests {
    let fake = FakeBazarr()

    func card(_ item: BazarrItem = .movie(radarrID: 7)) -> SubtitleCardModel { SubtitleCardModel(item: item, client: fake, polls: 3, pause: { _ in }) }

    func movie(have: [BazarrSubtitle] = [englishFile], missing: [BazarrLanguage] = [frenchForced], profile: Int? = 2) -> BazarrSubtitleState {
        BazarrSubtitleState(subtitles: have, missing: missing, profileID: profile)
    }

    @Test func loadsStateAndProfiles() async {
        await fake.set(movie: movie())
        await fake.set(profiles: [BazarrProfile(id: 2, name: "EN+FR")])
        let model = card()
        await model.load()
        #expect(model.content.value == .ready(movie()))
        #expect(model.profiles == [BazarrProfile(id: 2, name: "EN+FR")])
    }

    @Test func notInBazarr() async {
        await fake.set(movie: nil)
        let model = card()
        await model.load()
        #expect(model.content.value == .notInBazarr)
    }

    @Test func episodeCardUsesSeriesProfile() async {
        await fake.set(episodes: [episode(31, have: [englishFile])])
        await fake.set(seriesProfile: 4)
        let model = card(.episode(seriesID: 3, episodeID: 31))
        await model.load()
        #expect(model.content.value?.state?.profileID == 4)
        #expect(model.content.value?.state?.subtitles == [englishFile])
    }

    @Test func failedLoadIsFailed() async {
        await fake.set(failure: .unreachable("x"))
        let model = card()
        await model.load()
        guard case .failed(.unreachable, _) = model.content else {
            Issue.record("expected failed, got \(model.content)")
            return
        }
    }

    @Test func failedReloadKeepsValue() async {
        await fake.set(movie: movie())
        let model = card()
        await model.load()
        await fake.set(failure: .timedOut)
        await model.load()
        #expect(model.content.value == .ready(movie()))
    }

    @Test func profilesFailureDoesNotFailCard() async {
        await fake.set(movie: movie())
        await fake.set(profilesFailure: .notFound)
        let model = card()
        await model.load()
        #expect(model.content.value == .ready(movie()))
    }

    @Test func cancelledLoadIsNotFailure() async {
        await fake.set(movie: movie())
        await fake.set(failure: .cancelled)
        let model = card()
        await model.load()
        if case .failed = model.content { Issue.record("a cancelled load showed as failed") }
    }

    @Test func searchReloadsAndReportsFound() async throws {
        await fake.set(movie: movie())
        await fake.set(findable: ["fr"])
        let model = card()
        await model.load()
        #expect(try await model.search(frenchForced) == .found)
        #expect(model.content.value?.state?.missing.isEmpty == true)
        #expect(await fake.calls.contains("search/movie(radarrID: 7)/FR F"))
    }

    @Test func searchStillMissingReportsFalse() async throws {
        await fake.set(movie: movie())
        let model = card()
        await model.load()
        #expect(try await model.search(frenchForced) == .notFound)
    }

    @Test func searchMissingReturnsStillMissing() async throws {
        await fake.set(movie: movie(missing: [frenchForced, english]))
        await fake.set(findable: ["en"])
        let model = card()
        await model.load()
        #expect(try await model.searchMissing() == .found)
        #expect(model.content.value?.state?.missing == [frenchForced])
    }

    @Test func busyQueueGivesUpAsStillSearching() async throws {
        await fake.set(movie: movie())
        await fake.set(busy: 1)
        let model = card()
        await model.load()
        #expect(try await model.search(frenchForced) == .stillSearching)
        // Polled the item each time, without blocking on the queue.
        #expect(await fake.calls.filter { $0 == "movie/7" }.count == 4)
    }

    @Test func searchMissingNothingFoundIsNotFound() async throws {
        await fake.set(movie: movie())
        let model = card()
        await model.load()
        #expect(try await model.searchMissing() == .notFound)
    }

    @Test func deleteReloads() async throws {
        await fake.set(movie: movie())
        let model = card()
        await model.load()
        try await model.delete(englishFile)
        #expect(model.content.value?.state?.subtitles.isEmpty == true)
    }

    @Test func deleteFailureKeepsRow() async {
        await fake.set(movie: movie())
        let model = card()
        await model.load()
        await fake.set(writeFailure: .server(status: 500, message: "nope"))
        await #expect(throws: APIError.self) { try await model.delete(englishFile) }
        #expect(model.content.value?.state?.subtitles == [englishFile])
    }

    @Test func embeddedSubtitleIsNeverDeletedOrSynced() async {
        let embedded = BazarrSubtitle(name: "Spanish", code2: "es", path: nil)
        await fake.set(movie: movie(have: [embedded]))
        let model = card()
        await model.load()
        await #expect(throws: APIError.self) { try await model.delete(embedded) }
        await #expect(throws: APIError.self) { try await model.sync(embedded) }
        #expect(await fake.calls.filter { $0.hasPrefix("delete") || $0.hasPrefix("sync") }.isEmpty)
    }

    @Test func setProfileUpdatesState() async throws {
        await fake.set(movie: movie())
        let model = card()
        await model.load()
        try await model.setProfile(nil)
        #expect(model.content.value?.state?.profileID == nil)
        #expect(await fake.calls.contains("profile/none"))
    }

    @Test func downloadReloads() async throws {
        await fake.set(movie: movie())
        let model = card()
        await model.load()
        try await model.download(BazarrProviderResult(provider: "p", subtitle: "s1", language: "fr"))
        let calls = await fake.calls
        let downloaded = try #require(calls.firstIndex(of: "download/s1"))
        #expect(calls.lastIndex(of: "movie/7").map { $0 > downloaded } == true)
    }
}
