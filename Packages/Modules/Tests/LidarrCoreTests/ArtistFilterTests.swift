import Core
import Foundation
import LibraryManagerCore
import Testing
@testable import LidarrCore

@Suite struct ArtistFilterTests {
    func row(_ artist: Artist, on server: ServerTag = mainServer) -> Served<Artist> { Served(server: server, item: artist) }

    let rows: [Served<Artist>] = [
        Served(server: mainServer, item: Artist(id: 1, artistName: "The Beatles", sortName: "beatles", status: .ended, monitored: true,
                                                added: Date(timeIntervalSince1970: 100), statistics: ArtistStatistics(trackFileCount: 10, trackCount: 10, sizeOnDisk: 5))),
        Served(server: mainServer, item: Artist(id: 2, artistName: "Björk", status: .continuing, monitored: true,
                                                added: Date(timeIntervalSince1970: 300), statistics: ArtistStatistics(trackFileCount: 5, trackCount: 10, sizeOnDisk: 9))),
        Served(server: mainServer, item: Artist(id: 3, artistName: "Air", status: .continuing, monitored: false)),
    ]

    func names(_ result: [Served<Artist>]) -> [String] { result.map(\.item.artistName) }

    @Test func sortByNameUsesSortName() {
        #expect(names(ArtistFilter.apply(rows, query: "", filter: .all, sort: .name)) == ["Air", "The Beatles", "Björk"])
    }

    @Test func filterMissingTracks() {
        #expect(names(ArtistFilter.apply(rows, query: "", filter: .missingTracks, sort: .name)) == ["Björk"])
    }

    @Test func continuingAndEnded() {
        #expect(names(ArtistFilter.apply(rows, query: "", filter: .continuing, sort: .name)) == ["Air", "Björk"])
        #expect(names(ArtistFilter.apply(rows, query: "", filter: .ended, sort: .name)) == ["The Beatles"])
        #expect(names(ArtistFilter.apply(rows, query: "", filter: .unmonitored, sort: .name)) == ["Air"])
    }

    @Test func progressSortNilLast() {
        #expect(names(ArtistFilter.apply(rows, query: "", filter: .all, sort: .progress)) == ["The Beatles", "Björk", "Air"])
        #expect(names(ArtistFilter.apply(rows, query: "", filter: .all, sort: .sizeOnDisk)) == ["Björk", "The Beatles", "Air"])
        #expect(names(ArtistFilter.apply(rows, query: "", filter: .all, sort: .dateAdded)) == ["Björk", "The Beatles", "Air"])
    }

    @Test func searchIsDiacriticInsensitive() {
        #expect(names(ArtistFilter.apply(rows, query: " bjork ", filter: .all, sort: .name)) == ["Björk"])
    }

    @Test func sameArtistTwoServersSortsByServerName() {
        let twice = [row(Artist(id: 1, artistName: "Air"), on: otherServer), row(Artist(id: 1, artistName: "Air"))]
        #expect(ArtistFilter.apply(twice, query: "", filter: .all, sort: .name).map(\.server) == [mainServer, otherServer])
    }

    @Test func progressColours() {
        #expect(ArtistProgressKind(files: 10, total: 10, status: .ended, monitored: true) == .completeEnded)
        #expect(ArtistProgressKind(files: 10, total: 10, status: .continuing, monitored: true) == .completeContinuing)
        #expect(ArtistProgressKind(files: 1, total: 10, status: .continuing, monitored: true) == .missing)
        #expect(ArtistProgressKind(files: 1, total: 10, status: .continuing, monitored: false) == .unmonitored)
    }
}
