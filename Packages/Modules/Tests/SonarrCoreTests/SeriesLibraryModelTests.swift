import Core
import Foundation
import Testing
@testable import SonarrCore

@MainActor
@Suite struct SeriesLibraryModelTests {
    let fake = FakeSonarr()
    let a = Series(id: 1, title: "A", monitored: true)
    let b = Series(id: 2, title: "B", monitored: true)

    func loadedModel() async -> SeriesLibraryModel {
        await fake.set(series: [a, b])
        let model = SeriesLibraryModel(client: fake)
        await model.load()
        return model
    }

    @Test func loadPublishesSeries() async {
        let model = await loadedModel()
        #expect(model.visible.map(\.item.id) == [1, 2])
    }

    @Test func loadKeepsPreviousValueOnFailure() async {
        let model = await loadedModel()
        await fake.set(failure: .timedOut)
        await model.load()
        guard case let .failed(error, previous) = model.state else { Issue.record("expected failure"); return }
        #expect(error == .timedOut)
        #expect(previous?.map(\.item.id) == [1, 2])
        #expect(model.visible.map(\.item.id) == [1, 2])
    }

    @Test func toggleMonitoredIsOptimistic() async {
        let model = await loadedModel()
        await fake.set(holdMonitorCalls: true)
        let task = Task { await model.toggleMonitored(sid(1)) }
        while await !fake.hasHeldMonitorCall { await Task.yield() }
        #expect(model.visible.first { $0.item.id == 1 }?.item.monitored == false)
        await fake.releaseMonitorCall()
        await task.value
        #expect(model.visible.first { $0.item.id == 1 }?.item.monitored == false)
        #expect(await fake.calls.contains("monitor-series/1/false"))
    }

    @Test func toggleMonitoredRevertsOnError() async {
        let model = await loadedModel()
        await fake.set(failure: .unauthorized)
        await model.toggleMonitored(sid(1))
        #expect(model.visible.first { $0.item.id == 1 }?.item.monitored == true)
        #expect(model.lastActionError == .unauthorized)
    }

    @Test func deleteRemovesFromList() async {
        let model = await loadedModel()
        await model.delete(sid(1), deleteFiles: true)
        #expect(model.visible.map(\.item.id) == [2])
        #expect(await fake.calls.contains("delete/1/true"))
    }

    @Test func searchCallsCommand() async {
        let model = await loadedModel()
        await model.search(sid(2))
        #expect(await fake.calls.contains("search-series/2"))
        #expect(model.lastActionError == nil)
    }

    @Test func visibleAppliesQueryAndFilter() async {
        let model = await loadedModel()
        model.query = "b"
        #expect(model.visible.map(\.item.id) == [2])
    }

    /// The Library tints a series purple while anything of it is in the queue, as Sonarr does.
    @Test func loadMarksSeriesInTheQueue() async throws {
        // Episode 21 twice (a season pack and a retry), an upgrade of 22 which has a file, and an unmatched download.
        let json = #"""
        [{"id": 1, "seriesId": 2, "episodeId": 21, "status": "queued", "size": 0, "sizeleft": 0, "statusMessages": []},
         {"id": 2, "seriesId": 2, "episodeId": 21, "status": "downloading", "size": 0, "sizeleft": 0, "statusMessages": []},
         {"id": 3, "seriesId": 2, "episodeId": 22, "status": "downloading", "size": 0, "sizeleft": 0, "statusMessages": [],
          "episode": {"id": 22, "seriesId": 2, "seasonNumber": 1, "episodeNumber": 2, "hasFile": true, "monitored": true}},
         {"id": 4, "status": "warning", "size": 0, "sizeleft": 0, "statusMessages": []}]
        """#
        await fake.set(queue: try JSONDecoder().decode([SonarrQueueRecord].self, from: Data(json.utf8)))
        let model = await loadedModel()
        // Only episode 21 is new; the bar fills with it on top of the files.
        #expect(model.downloading == [sid(2): 1])
    }
}
