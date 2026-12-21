import Core
import Foundation
import LibraryManagerCore
import TestSupport
import Testing
@testable import LidarrCore

@Suite struct LidarrModelTests {
    func decode<T: Decodable>(_ type: T.Type, _ name: String) throws -> T {
        try JSONDecoder.server.decode(type, from: fixture(name, in: .module))
    }

    @Test func decodesArtists() throws {
        let artists = try decode([Artist].self, "artist")
        #expect(artists.count == 2)
        let bjork = artists[0]
        #expect(bjork.artistName == "Björk")
        #expect(bjork.sortName == "bjork")
        #expect(bjork.status == .continuing)
        #expect(bjork.monitorNewItems == .new)
        #expect(bjork.metadataProfileId == 1)
        #expect(bjork.statistics?.trackFileCount == 95)
        #expect(bjork.statistics?.trackCount == 120)
        #expect(bjork.statistics?.sizeOnDisk == 3_221_225_472)
        #expect(bjork.images.count == 2)
        #expect(bjork.tags == [3])
        let odd = artists[1]
        #expect(odd.status == .unknown)
        #expect(odd.statistics == nil)
        #expect(odd.images.isEmpty)
        #expect(odd.monitorNewItems == .all)
    }

    @Test func decodesAlbumsWithOddValues() throws {
        let albums = try decode([Album].self, "album")
        #expect(albums.map(\.group) == [.album, .ep, .other])
        #expect(albums[0].releaseDate == (try Date("1997-09-22T00:00:00Z", strategy: .iso8601)))
        #expect(albums[0].statistics?.isComplete == true)
        #expect(albums[1].releaseDate == nil)
        #expect(albums[1].statistics?.isComplete == false)
        #expect(albums[2].secondaryTypes.isEmpty)
        #expect(albums[2].statistics == nil)
    }

    @Test func albumGroupOrder() {
        #expect(AlbumGroup.allCases.map(\.title) == ["Albums", "EPs", "Singles", "Broadcasts", "Other"])
        #expect(AlbumGroup(albumType: "single") == .single)
        #expect(AlbumGroup(albumType: nil) == .other)
        #expect(AlbumGroup.album < AlbumGroup.other)
    }

    @Test func decodesTracks() throws {
        let tracks = try decode([Track].self, "track")
        #expect(tracks.count == 3)
        #expect(tracks[0].trackFileId == 101)
        let bonus = tracks[2]
        #expect(bonus.trackFileId == nil)
        #expect(bonus.trackNumber == "A1")
        #expect(bonus.mediumNumber == 2)
        #expect(!bonus.hasFile)
    }

    @Test func queueWithoutArtistDecodes() throws {
        let page = try decode(QueuePage<LidarrQueueRecord>.self, "queue")
        #expect(page.records.count == 2)
        #expect(page.records[0].artist?.artistName == "Björk")
        #expect(page.records[0].album?.title == "Fossora")
        #expect(page.records[1].artist == nil)
        #expect(page.records[1].statusMessages.isEmpty)
    }

    @Test func durations() {
        #expect(albumDuration(2_520_000) == "42 min")
        #expect(albumDuration(4_320_000) == "1 h 12 min")
        #expect(albumDuration(nil) == nil)
        #expect(albumDuration(0) == nil)
        #expect(trackDuration(187_000) == "3:07")
        #expect(trackDuration(nil) == nil)
    }

    @Test func monitorOptionTitles() {
        #expect(AlbumMonitorOption.allCases.map(\.rawValue) == ["all", "future", "missing", "existing", "latest", "first", "none"])
        #expect(AlbumMonitorOption.latest.title == "Latest Album")
        #expect(NewAlbumMonitoring.new.title == "New Albums")
    }
}
