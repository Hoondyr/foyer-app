import Core
import Foundation
import LibraryManagerCore
import Testing
@testable import RadarrCore

/// The library with two ticked Radarr servers.
@MainActor
@Suite struct MovieMultiServerTests {
    let main = FakeRadarr()
    let other = FakeRadarr()

    func loaded() async -> MovieLibraryModel {
        await main.set(movies: [Movie(id: 7, title: "Dune", monitored: true)])
        await other.set(movies: [Movie(id: 7, title: "Dune", monitored: true), Movie(id: 3, title: "Alien")])
        let model = MovieLibraryModel(servers: [ServerClient(tag: mainServer, client: main), ServerClient(tag: otherServer, client: other)])
        await model.load()
        return model
    }

    @Test func mergesBothServers() async {
        let model = await loaded()
        #expect(model.visible.map(\.id) == [sid(3, on: otherServer), sid(7), sid(7, on: otherServer)])
    }

    @Test func toggleMonitoredOnlyTouchesItsServer() async {
        let model = await loaded()
        await model.toggleMonitored(sid(7, on: otherServer))
        #expect(await other.calls.contains("monitor/7/false"))
        #expect(!(await main.calls.contains { $0.hasPrefix("monitor") }))
    }

    @Test func oneServerFailingShowsTheOthers() async {
        await main.set(failure: .unauthorized)
        let model = await loaded()
        #expect(model.visible.map(\.item.title) == ["Alien", "Dune"])
        #expect(model.failures == [ServerFailure(server: mainServer, error: .unauthorized)])
    }

    @Test func bulkDeleteSplitsByServer() async {
        let model = await loaded()
        model.selection = ItemSelection(isSelecting: true, ids: [sid(7), sid(3, on: otherServer)])
        #expect(await model.bulkDelete(deleteFiles: false, addImportExclusion: false) == BulkOutcome(succeeded: 2))
        #expect(await main.calls.contains("delete-movies/[7]/false/false"))
        #expect(await other.calls.contains("delete-movies/[3]/false/false"))
    }

    @Test func bulkPartialFailureKeepsOnlyTheFailedPicks() async {
        let model = await loaded()
        model.selection = ItemSelection(isSelecting: true, ids: [sid(7), sid(3, on: otherServer)])
        await other.set(failure: .unreachable("down"))
        let outcome = await model.bulkDelete(deleteFiles: false, addImportExclusion: false)
        #expect(outcome?.failures == [ServerFailure(server: otherServer, error: .unreachable("down"))])
        #expect(model.selection.isSelecting)
        #expect(model.selection.ids == [sid(3, on: otherServer)])
    }
}
