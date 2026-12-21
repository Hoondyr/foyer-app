import Core
import Foundation
import Testing
@testable import SonarrCore

/// Under an unmonitored series a season or episode can't be monitored or unmonitored
/// (Sonarr's web UI still allows unmonitoring), and everything under an
/// unmonitored parent shows as greyed.
@MainActor
@Suite struct MonitorRulesTests {
    let fake = FakeSonarr()

    func model(seriesMonitored: Bool, seasonMonitored: Bool, episodeMonitored: Bool) async -> SeriesDetailModel {
        await fake.set(series: [Series(id: 1, title: "Show",
                                       seasons: [Season(seasonNumber: 1, monitored: seasonMonitored)], monitored: seriesMonitored)])
        await fake.set(episodes: [Episode(id: 10, seriesId: 1, seasonNumber: 1, episodeNumber: 1, monitored: episodeMonitored)])
        let model = SeriesDetailModel(seriesID: 1, client: fake)
        await model.load()
        return model
    }

    @Test func noTogglesUnderUnmonitoredSeries() {
        #expect(!MonitorRules.canToggle(monitored: true, seriesMonitored: false))
        #expect(!MonitorRules.canToggle(monitored: false, seriesMonitored: false))
        #expect(MonitorRules.canToggle(monitored: false, seriesMonitored: true))
        #expect(MonitorRules.canToggle(monitored: true, seriesMonitored: true))
    }

    @Test func monitoredSeasonUnderUnmonitoredSeriesIsLocked() async {
        let model = await model(seriesMonitored: false, seasonMonitored: true, episodeMonitored: true)
        #expect(!model.canToggleSeason(1))
        #expect(!model.canToggleEpisode(10))
        await model.toggleSeason(1)
        #expect(await fake.calls.filter { $0.hasPrefix("monitor") }.isEmpty)
    }

    @Test func effectiveMonitoringNeedsEveryParent() {
        #expect(MonitorRules.isEffectivelyMonitored(series: true, season: true, episode: true))
        #expect(!MonitorRules.isEffectivelyMonitored(series: false, season: true, episode: true))
        #expect(!MonitorRules.isEffectivelyMonitored(series: true, season: false, episode: true))
        #expect(MonitorRules.isEffectivelyMonitored(series: true, season: true, episode: nil))
    }

    @Test func episodeToggleSendsWrite() async {
        let model = await model(seriesMonitored: true, seasonMonitored: true, episodeMonitored: true)
        await model.toggleEpisode(10)
        #expect(await fake.calls.contains("monitor-episodes/[10]/false"))
        #expect(model.episodesBySeason[1]?.first?.monitored == false)
    }

    @Test func blockedEpisodeToggleSendsNothing() async {
        let model = await model(seriesMonitored: false, seasonMonitored: true, episodeMonitored: false)
        #expect(!model.canToggleEpisode(10))
        await model.toggleEpisode(10)
        #expect(await fake.calls.filter { $0.hasPrefix("monitor") }.isEmpty)
    }

    @Test func blockedSeasonToggleSendsNothing() async {
        let model = await model(seriesMonitored: false, seasonMonitored: false, episodeMonitored: false)
        #expect(!model.canToggleSeason(1))
        await model.toggleSeason(1)
        #expect(await fake.calls.filter { $0.hasPrefix("monitor") }.isEmpty)
    }

    @Test func episodeUnderUnmonitoredSeasonIsGreyed() async {
        let model = await model(seriesMonitored: true, seasonMonitored: false, episodeMonitored: true)
        let episode = try! #require(model.episodesBySeason[1]?.first)
        #expect(!model.isEffectivelyMonitored(episode))
    }
}
