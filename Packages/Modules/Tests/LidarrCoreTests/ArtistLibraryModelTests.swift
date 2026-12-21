import Core
import Foundation
import LibraryManagerCore
import Testing
@testable import LidarrCore

@MainActor
@Suite struct ArtistLibraryModelTests {
    let fake = FakeLidarr()

    @Test func loadsAndFilters() async {
        await fake.set(artists: [Artist(id: 1, artistName: "Björk"), Artist(id: 2, artistName: "Air", monitored: false)])
        let model = ArtistLibraryModel(client: fake)
        await model.load()
        #expect(model.visible.map(\.item.artistName) == ["Air", "Björk"])
        model.filter = .monitored
        #expect(model.visible.map(\.item.artistName) == ["Björk"])
    }

    @Test func allFailShowsError() async {
        await fake.set(failure: .unauthorized)
        let model = ArtistLibraryModel(client: fake)
        await model.load()
        #expect(model.state.error == .unauthorized)
        #expect(model.failures.isEmpty)
    }

    @Test func cancelledLoadRestores() async {
        await fake.set(artists: [Artist(id: 1, artistName: "Björk")])
        let model = ArtistLibraryModel(client: fake)
        await model.load()
        await fake.set(failure: .cancelled)
        await model.load()
        #expect(model.state.value?.count == 1)
        #expect(model.state.error == nil)
    }

    @Test func toggleMonitoredFailureRestores() async {
        await fake.set(artists: [Artist(id: 1, artistName: "Björk", monitored: true)])
        let model = ArtistLibraryModel(client: fake)
        await model.load()
        await fake.set(writeFailure: .server(status: 500, message: nil))
        await model.toggleMonitored(sid(1))
        #expect(model.visible.first?.item.monitored == true)
        #expect(model.lastActionError != nil)
    }

    @Test func toggleMonitoredSends() async {
        await fake.set(artists: [Artist(id: 1, artistName: "Björk", monitored: true)])
        let model = ArtistLibraryModel(client: fake)
        await model.load()
        await model.toggleMonitored(sid(1))
        #expect(model.visible.first?.item.monitored == false)
        #expect(await fake.calls.contains("monitor-artist/1/false"))
    }

    @Test func deleteRemovesRow() async {
        await fake.set(artists: [Artist(id: 1, artistName: "Björk"), Artist(id: 2, artistName: "Air")])
        let model = ArtistLibraryModel(client: fake)
        await model.load()
        await model.delete(sid(1), deleteFiles: true)
        #expect(model.visible.map(\.item.id) == [2])
        #expect(await fake.calls.contains("delete-artist/1/true/false"))
    }

    @Test func insertAddsOnce() async {
        await fake.set(artists: [Artist(id: 1, artistName: "Björk")])
        let model = ArtistLibraryModel(client: fake)
        await model.load()
        model.insert(Artist(id: 5, artistName: "Air"), on: mainServer)
        model.insert(Artist(id: 5, artistName: "Air"), on: mainServer)
        #expect(model.visible.map(\.item.id) == [5, 1])
    }
}

/// The library with two ticked Lidarr servers. Also run in the Release build on CI.
@MainActor
@Suite struct ArtistMultiServerTests {
    let main = FakeLidarr()
    let other = FakeLidarr()

    func loaded() async -> ArtistLibraryModel {
        await main.set(artists: [Artist(id: 1, artistName: "Air"), Artist(id: 2, artistName: "Björk")])
        await other.set(artists: [Artist(id: 1, artistName: "Air"), Artist(id: 9, artistName: "Cocteau Twins")])
        let model = ArtistLibraryModel(servers: [ServerClient(tag: mainServer, client: main), ServerClient(tag: otherServer, client: other)])
        await model.load()
        return model
    }

    @Test func eachRowKeepsItsServer() async {
        for _ in 0..<50 {
            let model = await loaded()
            #expect(model.visible.map(\.id) == [sid(1), sid(1, on: otherServer), sid(2), sid(9, on: otherServer)])
        }
    }

    @Test func oneServerFailsOthersShow() async {
        await other.set(failure: .unreachable("down"))
        let model = await loaded()
        #expect(model.visible.map(\.item.artistName) == ["Air", "Björk"])
        #expect(model.failures.map(\.server) == [otherServer])
    }

    @Test func toggleOnlyTouchesItsServer() async {
        let model = await loaded()
        await model.toggleMonitored(sid(1, on: otherServer))
        #expect(await other.calls.contains("monitor-artist/1/false"))
        #expect(!(await main.calls.contains { $0.hasPrefix("monitor-artist") }))
    }
}
