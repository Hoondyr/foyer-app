import Core
import Foundation
import Testing
@testable import LidarrCore

@MainActor
@Suite struct AlbumDownloadTests {
    let fake = FakeLidarr()
    let queue = #"[{"id": 1, "artistId": 1, "albumId": 3, "status": "downloading", "size": 10, "sizeleft": 5, "statusMessages": []}, {"id": 2, "artistId": 1, "albumId": 5, "status": "queued", "size": 10, "sizeleft": 10, "statusMessages": []}]"#

    func records() throws -> [LidarrQueueRecord] {
        try JSONDecoder().decode([LidarrQueueRecord].self, from: Data(queue.utf8))
    }

    @Test func artistRowsGetTheirAlbumsState() async throws {
        await fake.set(artists: [Artist(id: 1, artistName: "Björk")])
        await fake.set(albums: [Album(id: 3, title: "Homogenic", artistId: 1), Album(id: 5, title: "Vespertine", artistId: 1)])
        let model = ArtistDetailModel(artistID: 1, client: fake)
        await model.load()
        await fake.set(queueDetails: try records())
        await model.refreshDownloads()
        #expect(model.downloads[3]?.status == .downloading)
        #expect(model.downloads[5]?.status == .queued)
    }

    @Test func albumScreenPicksItsOwnAndWaitsForTheAlbum() async throws {
        await fake.set(artists: [Artist(id: 1, artistName: "Björk")])
        await fake.set(albums: [Album(id: 3, title: "Homogenic", artistId: 1)])
        await fake.set(queueDetails: try records())
        let model = AlbumDetailModel(albumID: 3, client: fake)
        await model.refreshDownloads()
        #expect(!(await fake.calls.contains("queue-details")))
        await model.load()
        await model.refreshDownloads()
        #expect(model.download?.status == .downloading)
        #expect(model.download?.progress == 0.5)
    }
}
