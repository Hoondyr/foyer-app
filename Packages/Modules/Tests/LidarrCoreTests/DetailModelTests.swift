import Core
import Foundation
import LibraryManagerCore
import Testing
@testable import LidarrCore

func day(_ text: String) -> Date { try! Date(text + "T00:00:00Z", strategy: .iso8601) }

@MainActor
@Suite struct ArtistDetailModelTests {
    let fake = FakeLidarr()

    func loaded(artistMonitored: Bool = true) async -> ArtistDetailModel {
        await fake.set(artists: [Artist(id: 1, artistName: "Björk", monitored: artistMonitored)])
        await fake.set(albums: [
            Album(id: 3, title: "Homogenic", artistId: 1, albumType: "Album", releaseDate: day("1997-09-22")),
            Album(id: 4, title: "Joga", artistId: 1, monitored: false, albumType: "EP"),
            Album(id: 5, title: "Vespertine", artistId: 1, albumType: "Album", releaseDate: day("2001-08-27")),
            Album(id: 6, title: "Debut", artistId: 1, albumType: "album", releaseDate: nil),
            Album(id: 7, title: "Mix", artistId: 1, albumType: "Mixtape"),
        ])
        let model = ArtistDetailModel(artistID: 1, client: fake)
        await model.load()
        return model
    }

    @Test func albumsGroupedAndOrdered() async {
        let model = await loaded()
        #expect(model.groups == [.album, .ep, .other])
        #expect(model.albumsByGroup[.album]?.map(\.title) == ["Vespertine", "Homogenic", "Debut"])
        #expect(model.albumsByGroup[.single] == nil)
    }

    @Test func albumMonitorFailureRestores() async {
        let model = await loaded()
        await fake.set(writeFailure: .server(status: 500, message: nil))
        await model.toggleAlbumMonitored(3)
        #expect(model.albums.first { $0.id == 3 }?.monitored == true)
        #expect(model.lastActionError != nil)
    }

    @Test func albumMonitorTapsSerialise() async {
        let model = await loaded()
        await fake.set(holdWrites: true)
        async let first: Void = model.toggleAlbumMonitored(3)
        async let second: Void = model.toggleAlbumMonitored(3)
        while await fake.heldWriteCount == 0 { await Task.yield() }
        #expect(await fake.heldWriteCount == 1)
        await fake.releaseWrites()
        _ = await (first, second)
        #expect(await fake.calls.filter { $0.hasPrefix("monitor-albums") } == ["monitor-albums/3/false", "monitor-albums/3/true"])
        #expect(model.albums.first { $0.id == 3 }?.monitored == true)
    }

    @Test func cannotMonitorAlbumUnderUnmonitoredArtist() async {
        let model = await loaded(artistMonitored: false)
        #expect(!model.canToggleAlbum(4))
        #expect(model.canToggleAlbum(3))
        await model.toggleAlbumMonitored(4)
        #expect(!(await fake.calls.contains { $0.hasPrefix("monitor-albums") }))
        #expect(!model.isEffectivelyMonitored(model.albums[0]))
    }

    @Test func toggleArtistFailureRestores() async {
        let model = await loaded()
        await fake.set(writeFailure: .server(status: 500, message: nil))
        await model.toggleArtistMonitored()
        #expect(model.artist.value?.monitored == true)
    }

    @Test func cancelledLoadRestores() async {
        let model = await loaded()
        await fake.set(failure: .cancelled)
        await model.load()
        #expect(model.artist.value?.artistName == "Björk")
        #expect(model.artist.error == nil)
    }

    @Test func unchangedDraftSendsNothing() async {
        let model = await loaded()
        let draft = ArtistEditDraft(artist: model.artist.value!)
        #expect(await model.save(draft, moveFiles: false))
        #expect(!(await fake.calls.contains { $0.hasPrefix("update-artist") }))
    }
}

@MainActor
@Suite struct AlbumDetailModelTests {
    let fake = FakeLidarr()

    func loaded(artistMonitored: Bool = true) async -> AlbumDetailModel {
        await fake.set(artists: [Artist(id: 1, artistName: "Björk", monitored: artistMonitored)])
        await fake.set(albums: [Album(id: 3, title: "Homogenic", artistId: 1)])
        await fake.set(tracks: [
            Track(id: 31, albumId: 3, absoluteTrackNumber: 2, mediumNumber: 1),
            Track(id: 40, albumId: 3, trackNumber: "A1", absoluteTrackNumber: 1, mediumNumber: 2),
            Track(id: 30, albumId: 3, absoluteTrackNumber: 1, mediumNumber: 1),
        ])
        let model = AlbumDetailModel(albumID: 3, client: fake)
        await model.load()
        return model
    }

    @Test func tracksGroupedByMedium() async {
        let model = await loaded()
        #expect(model.media == [1, 2])
        #expect(model.tracksByMedium[1]?.map(\.id) == [30, 31])
        #expect(model.tracksByMedium[2]?.map(\.id) == [40])
    }

    @Test func loadsArtistAfterAlbum() async {
        let model = await loaded()
        #expect(model.artist?.artistName == "Björk")
        #expect(await fake.calls.contains("artist/1"))
    }

    @Test func toggleMonitoredFailureRestores() async {
        let model = await loaded()
        await fake.set(writeFailure: .server(status: 500, message: nil))
        await model.toggleMonitored()
        #expect(model.album.value?.monitored == true)
        #expect(model.lastActionError != nil)
    }

    @Test func toggleBlockedUnderUnmonitoredArtist() async {
        let model = await loaded(artistMonitored: false)
        // Monitored album under an unmonitored artist can still be unmonitored.
        #expect(model.canToggleMonitored)
        await model.toggleMonitored()
        #expect(model.album.value?.monitored == false)
        #expect(!model.canToggleMonitored)
    }

    @Test func cancelledLoadRestores() async {
        let model = await loaded()
        await fake.set(failure: .cancelled)
        await model.load()
        #expect(model.album.value?.title == "Homogenic")
        #expect(model.album.error == nil)
    }
}

@Suite struct ArtistEditTests {
    let artist = Artist(id: 1, artistName: "Björk", path: "/music/Björk", qualityProfileId: 2, metadataProfileId: 1, monitored: true, monitorNewItems: .all, tags: [3])

    @Test func draftEmptyAtStart() {
        let draft = ArtistEditDraft(artist: artist)
        #expect(draft.isEmpty)
        #expect(!draft.pathChanged)
    }

    @Test func draftSendsOnlyChanges() {
        var draft = ArtistEditDraft(artist: artist)
        draft.metadataProfileID = 2
        let raw: JSONValue = .object(["id": .number(1), "metadataProfileId": .number(1), "qualityProfileId": .number(2), "links": .array([]), "monitored": .bool(true)])
        let sent = draft.apply(to: raw)
        #expect(sent["metadataProfileId"] == .number(2))
        #expect(sent["qualityProfileId"] == .number(2))
        #expect(sent["links"] == .array([]))
        #expect(sent["monitorNewItems"] == nil)
        #expect(!draft.isEmpty)
    }

    @Test func pathAndTags() {
        var draft = ArtistEditDraft(artist: artist)
        draft.path = "/other/Björk"
        draft.tagIDs = [3, 1]
        draft.monitorNewItems = .new
        let sent = draft.apply(to: .object([:]))
        #expect(draft.pathChanged)
        #expect(sent["path"] == .string("/other/Björk"))
        #expect(sent["tags"] == .array([.number(1), .number(3)]))
        #expect(sent["monitorNewItems"] == .string("new"))
    }
}

@MainActor
@Suite struct ArtistAddModelTests {
    let fake = FakeLidarr()

    func defaults() -> UserDefaults {
        let name = "lidarr-add-\(UUID().uuidString)"
        return UserDefaults(suiteName: name)!
    }

    @Test func remembersMetadataProfile() async {
        await fake.set(metadata: [MetadataProfile(id: 1, name: "Standard"), MetadataProfile(id: 2, name: "Everything")])
        let store = defaults()
        let first = ArtistAddModel(client: fake, defaults: store)
        await first.load()
        #expect(first.selectedMetadataProfileID == 1)
        first.selectedMetadataProfileID = 2
        first.rememberSelection()
        let second = ArtistAddModel(client: fake, defaults: store)
        await second.load()
        #expect(second.selectedMetadataProfileID == 2)
        #expect(second.canSubmit)
    }

    @Test func cannotSubmitWithoutMetadataProfile() async {
        await fake.set(metadata: [])
        let model = ArtistAddModel(client: fake, defaults: defaults())
        await model.load()
        #expect(!model.canSubmit)
        #expect(model.addOptions(monitor: .all, monitorNewItems: .all) == nil)
    }

    @Test func optionsCarryChoices() async {
        let model = ArtistAddModel(client: fake, defaults: defaults())
        await model.load()
        model.options.monitored = false
        let options = model.addOptions(monitor: .latest, monitorNewItems: .new, tags: [4])
        #expect(options == ArtistAddOptions(
            qualityProfileID: 2, metadataProfileID: 1, rootFolderPath: "/music", monitor: .none, monitorNewItems: .new, tags: [4], searchNow: false
        ))
    }
}

@MainActor
@Suite struct ArtistDetailReplaceTests {
    let fake = FakeLidarr()

    /// An album changed on its own screen shows on the artist screen without a reload.
    @Test func replaceUpdatesGroups() async {
        await fake.set(artists: [Artist(id: 1, artistName: "Björk")])
        await fake.set(albums: [Album(id: 3, title: "Homogenic", artistId: 1, monitored: true, albumType: "Album")])
        let model = ArtistDetailModel(artistID: 1, client: fake)
        await model.load()
        model.replace(Album(id: 3, title: "Homogenic", artistId: 1, monitored: false, albumType: "Album"))
        #expect(model.albumsByGroup[.album]?.first?.monitored == false)
        // An album the screen doesn't hold is ignored.
        model.replace(Album(id: 99, title: "Other", artistId: 1))
        #expect(model.albums.count == 1)
    }
}
