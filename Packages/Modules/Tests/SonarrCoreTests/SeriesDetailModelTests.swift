import Core
import Foundation
import Testing
@testable import SonarrCore

@MainActor
@Suite struct SeriesDetailModelTests {
    let fake = FakeSonarr()

    func episode(_ id: Int, season: Int, number: Int, monitored: Bool = true, fileID: Int? = nil) -> Episode {
        Episode(id: id, seriesId: 1, seasonNumber: season, episodeNumber: number, hasFile: fileID != nil, monitored: monitored, episodeFileId: fileID)
    }

    func loadedModel() async -> SeriesDetailModel {
        let seasons = (0...3).map { Season(seasonNumber: $0, monitored: $0 > 0) }
        await fake.set(series: [Series(id: 1, title: "Show", seasons: seasons)])
        await fake.set(episodes: [
            episode(10, season: 1, number: 2), episode(11, season: 1, number: 1, fileID: 100),
            episode(20, season: 2, number: 1), episode(30, season: 3, number: 1), episode(1, season: 0, number: 1, monitored: false),
        ])
        await fake.set(files: [EpisodeFile(id: 100, size: 1_000, qualityName: "WEBDL-1080p", relativePath: nil)])
        let model = SeriesDetailModel(seriesID: 1, client: fake)
        await model.load()
        return model
    }

    @Test func groupsEpisodesBySeasonDescendingWithSpecialsLast() async {
        let model = await loadedModel()
        #expect(model.seasonOrder == [3, 2, 1, 0])
        #expect(model.episodesBySeason[1]?.map(\.episodeNumber) == [1, 2])
        #expect(model.files[100]?.qualityName == "WEBDL-1080p")
    }

    @Test func toggleSeasonUpdatesSeasonAndEpisodes() async {
        let model = await loadedModel()
        await model.toggleSeason(1)
        #expect(model.series.value?.seasons.first { $0.seasonNumber == 1 }?.monitored == false)
        #expect(model.episodesBySeason[1]?.allSatisfy { !$0.monitored } == true)
        #expect(await fake.calls.contains("monitor-season/1/false"))
    }

    @Test func toggleEpisodeRevertsOnError() async {
        let model = await loadedModel()
        await fake.set(failure: .unreachable("x"))
        await model.toggleEpisode(10)
        #expect(model.episodesBySeason[1]?.first { $0.id == 10 }?.monitored == true)
        #expect(model.lastActionError == .unreachable("x"))
    }

    @Test func toggleSeriesMonitored() async {
        let model = await loadedModel()
        await model.toggleSeriesMonitored()
        #expect(model.series.value?.monitored == false)
        #expect(await fake.calls.contains("monitor-series/1/false"))
    }

    @Test func searchSeasonAndEpisode() async {
        let model = await loadedModel()
        await model.searchSeason(2)
        await model.searchEpisode(30)
        #expect(await fake.calls.contains("search-season/2"))
        #expect(await fake.calls.contains("search-episodes/[30]"))
    }
}
