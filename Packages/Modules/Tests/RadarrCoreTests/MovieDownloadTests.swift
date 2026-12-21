import Core
import Foundation
import Testing
@testable import RadarrCore

@MainActor
@Suite struct MovieDownloadTests {
    let fake = FakeRadarr()

    func records(_ json: String) throws -> [RadarrQueueRecord] {
        try JSONDecoder().decode([RadarrQueueRecord].self, from: Data(json.utf8))
    }

    @Test func showsDownloadAndReloadsWhenItLeaves() async throws {
        await fake.set(movies: [Movie(id: 7, title: "Dune")])
        let model = MovieDetailModel(movieID: 7, client: fake)
        await model.load()
        await fake.set(queueDetails: try records(#"[{"id": 1, "movieId": 7, "status": "queued", "size": 10, "sizeleft": 10, "statusMessages": []}, {"id": 3, "status": "downloading", "size": 10, "sizeleft": 1, "statusMessages": []}, {"id": 2, "movieId": 7, "status": "downloading", "size": 10, "sizeleft": 5, "statusMessages": []}]"#))
        await model.refreshDownloads()
        #expect(model.download?.status == .downloading)
        #expect(model.download?.progress == 0.5)
        await fake.set(queueDetails: [])
        await model.refreshDownloads()
        #expect(model.download == nil)
        #expect(await fake.calls.filter { $0 == "movie/7" }.count == 2)
    }
}
