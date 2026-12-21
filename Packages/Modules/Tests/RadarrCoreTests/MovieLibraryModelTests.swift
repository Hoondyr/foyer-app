import Core
import Foundation
import Testing
@testable import RadarrCore

@MainActor
@Suite struct MovieLibraryModelTests {
    let fake = FakeRadarr()

    func loadedModel() async -> MovieLibraryModel {
        await fake.set(movies: [Movie(id: 1, title: "A", monitored: true), Movie(id: 2, title: "B")])
        let model = MovieLibraryModel(client: fake)
        await model.load()
        return model
    }

    @Test func toggleMonitoredRevertsOnError() async {
        let model = await loadedModel()
        await fake.set(failure: .unauthorized)
        await model.toggleMonitored(sid(1))
        #expect(model.visible.first { $0.item.id == 1 }?.item.monitored == true)
        #expect(model.lastActionError == .unauthorized)
    }

    @Test func toggleMonitoredSucceeds() async {
        let model = await loadedModel()
        await model.toggleMonitored(sid(1))
        #expect(model.visible.first { $0.item.id == 1 }?.item.monitored == false)
        #expect(await fake.calls.contains("monitor/1/false"))
    }

    @Test func deleteRemovesFromList() async {
        let model = await loadedModel()
        await model.delete(sid(2), deleteFiles: false)
        #expect(model.visible.map(\.item.id) == [1])
    }

    @Test func detailToggleAndSearch() async {
        await fake.set(movies: [Movie(id: 7, title: "Dune", monitored: true)])
        let detail = MovieDetailModel(movieID: 7, client: fake)
        await detail.load()
        await detail.toggleMonitored()
        #expect(detail.movie.value?.monitored == false)
        await detail.search()
        #expect(await fake.calls.contains("search/7"))
    }

    /// The Library shows a movie as Downloading while it is in the queue, as Radarr does.
    @Test func loadMarksMoviesInTheQueue() async throws {
        let json = #"[{"id": 1, "movieId": 8, "status": "downloading", "size": 0, "sizeleft": 0, "statusMessages": []}]"#
        await fake.set(queue: try JSONDecoder().decode([RadarrQueueRecord].self, from: Data(json.utf8)))
        await fake.set(movies: [Movie(id: 7, title: "A"), Movie(id: 8, title: "B")])
        let model = MovieLibraryModel(client: fake)
        await model.load()
        #expect(model.downloading == [sid(8): 0])
    }
}
