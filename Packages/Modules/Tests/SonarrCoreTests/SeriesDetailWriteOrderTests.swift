import Core
import Foundation
import Testing
@testable import SonarrCore

/// Monitor writes are GET-then-PUT on the server, so two quick toggles must not overlap.
@MainActor
@Suite struct SeriesDetailWriteOrderTests {
    let fake = FakeSonarr()

    func loadedModel() async -> SeriesDetailModel {
        await fake.set(series: [Series(id: 1, title: "Show", seasons: [Season(seasonNumber: 1, monitored: true)])])
        let model = SeriesDetailModel(seriesID: 1, client: fake)
        await model.load()
        return model
    }

    @Test func quickSeasonTogglesAreSerialized() async {
        let model = await loadedModel()
        await fake.set(holdWrites: true)
        async let first: Void = model.toggleSeason(1)
        async let second: Void = model.toggleSeason(1)
        while await fake.heldWriteCount == 0 { await Task.yield() }
        for _ in 0..<50 { await Task.yield() }
        #expect(await fake.heldWriteCount == 1)
        await fake.releaseWrites()
        _ = await (first, second)
        let writes = await fake.calls.filter { $0.hasPrefix("monitor-season") }
        #expect(writes == ["monitor-season/1/false", "monitor-season/1/true"])
    }

    @Test func cancelledReloadKeepsLoadedSeries() async {
        let model = await loadedModel()
        await fake.set(failure: .cancelled)
        await model.load()
        guard case let .loaded(series) = model.series else { Issue.record("expected loaded, got \(model.series)"); return }
        #expect(series.id == 1)
    }
}
