import Core
import Foundation
import LibraryManagerCore
import Testing
@testable import SonarrCore

/// The library with two ticked Sonarr servers.
@MainActor
@Suite struct SeriesMultiServerTests {
    let main = FakeSonarr()
    let other = FakeSonarr()

    func loaded() async -> SeriesLibraryModel {
        await main.set(series: [Series(id: 1, title: "Andor", monitored: true), Series(id: 2, title: "Severance")])
        await other.set(series: [Series(id: 1, title: "Andor", monitored: true), Series(id: 9, title: "Bluey")])
        let model = SeriesLibraryModel(servers: [ServerClient(tag: mainServer, client: main), ServerClient(tag: otherServer, client: other)])
        await model.load()
        return model
    }

    @Test func mergesBothServers() async {
        let model = await loaded()
        #expect(model.visible.map(\.item.title) == ["Andor", "Andor", "Bluey", "Severance"])
        #expect(model.failures.isEmpty)
    }

    @Test func sameSeriesOnTwoServersIsTwoRowsInServerNameOrder() async {
        let model = await loaded()
        #expect(model.visible.prefix(2).map(\.id) == [sid(1), sid(1, on: otherServer)])
    }

    @Test func toggleMonitoredOnlyTouchesItsServer() async {
        let model = await loaded()
        await model.toggleMonitored(sid(1, on: otherServer))
        #expect(await other.calls.contains("monitor-series/1/false"))
        #expect(!(await main.calls.contains { $0.hasPrefix("monitor-series") }))
        #expect(model.visible.first { $0.id == sid(1) }?.item.monitored == true)
        #expect(model.visible.first { $0.id == sid(1, on: otherServer) }?.item.monitored == false)
    }

    @Test func oneServerFailingShowsTheOthers() async {
        await other.set(failure: .unreachable("down"))
        let model = await loaded()
        #expect(model.visible.map(\.item.id) == [1, 2])
        #expect(model.failures == [ServerFailure(server: otherServer, error: .unreachable("down"))])
        guard case .loaded = model.state else { Issue.record("expected loaded, got \(model.state)"); return }
    }

    @Test func allServersFailingIsFailed() async {
        await main.set(failure: .timedOut)
        await other.set(failure: .unreachable("down"))
        let model = await loaded()
        guard case let .failed(error, _) = model.state else { Issue.record("expected failed, got \(model.state)"); return }
        #expect(error == .timedOut)
    }

    @Test func replaceTargetsTheRightServer() async {
        let model = await loaded()
        model.replace(Series(id: 1, title: "Andor (edited)"), on: otherServer.id)
        #expect(model.visible.first { $0.id == sid(1) }?.item.title == "Andor")
        #expect(model.visible.first { $0.id == sid(1, on: otherServer) }?.item.title == "Andor (edited)")
    }

    @Test func bulkEditSplitsByServer() async {
        let model = await loaded()
        model.selection = ItemSelection(isSelecting: true, ids: [sid(1), sid(2), sid(1, on: otherServer)])
        #expect(await model.bulkEdit(SeriesBulkEdit(monitored: false)) == BulkOutcome(succeeded: 3))
        #expect(await main.calls.contains("edit-series/[1, 2]"))
        #expect(await other.calls.contains("edit-series/[1]"))
        #expect(!model.selection.isSelecting)
    }

    @Test func bulkEditPartialFailureKeepsSelection() async {
        let model = await loaded()
        model.selection = ItemSelection(isSelecting: true, ids: [sid(2), sid(9, on: otherServer)])
        await other.set(failure: .unreachable("down"))
        let outcome = await model.bulkEdit(SeriesBulkEdit(monitored: false))
        #expect(outcome == BulkOutcome(succeeded: 1, failures: [ServerFailure(server: otherServer, error: .unreachable("down"))]))
        #expect(model.selection.isSelecting)
        #expect(model.lastActionError == .unreachable("down"))
        // Only the picks on the server that failed stay, ready for a retry.
        #expect(model.selection.ids == [sid(9, on: otherServer)])
    }

    @Test func selectedServersNamesWhereThePicksAre() async {
        let model = await loaded()
        model.selection = ItemSelection(isSelecting: true, ids: [sid(2)])
        #expect(model.selectedServers == [mainServer.id])
        model.selection.toggle(sid(9, on: otherServer))
        #expect(model.selectedServers == [mainServer.id, otherServer.id])
    }
}
