import Core
import Foundation
import LibraryManagerCore
import TestSupport
import Testing
@testable import SonarrCore

@Suite struct SeriesBulkEditBodyTests {
    @Test func bodyHasOnlyChangedFields() {
        let body = SeriesBulkEdit(monitored: true).body(ids: [1, 2])
        #expect(body == .object(["seriesIds": .array([.number(1), .number(2)]), "monitored": .bool(true)]))
    }

    @Test func rootFolderBodyCarriesMove() {
        let body = SeriesBulkEdit(rootFolderPath: "/tv2", moveFiles: true).body(ids: [1])
        #expect(body["rootFolderPath"] == .string("/tv2"))
        #expect(body["moveFiles"] == .bool(true))
        #expect(body["monitored"] == nil)
    }

    @Test func everyFieldWritten() {
        let body = SeriesBulkEdit(qualityProfileID: 4, seriesType: .daily, seasonFolder: false).body(ids: [1])
        #expect(body["qualityProfileId"] == .number(4))
        #expect(body["seriesType"] == .string("daily"))
        #expect(body["seasonFolder"] == .bool(false))
    }

    @Test func tagsDefaultToAdd() {
        let body = SeriesBulkEdit(tags: [3]).body(ids: [1])
        #expect(body["tags"] == .array([.number(3)]))
        #expect(body["applyTags"] == .string("add"))
        #expect(SeriesBulkEdit(tags: [], applyTags: .replace).body(ids: [1])["applyTags"] == .string("replace"))
    }

    @Test func editSendsPut() async throws {
        let host = uniqueHost()
        let client = SonarrClient(http: HTTPClient(session: StubURLProtocol.session()), connection: Connection(baseURL: URL(string: "https://\(host)/")!, apiKey: "k"))
        StubURLProtocol.route(host: host, ["PUT /api/v3/series/editor": .json(Data("[]".utf8), status: 202)])
        try await client.editSeries(ids: [1, 2], SeriesBulkEdit(monitored: false))
        let body = try JSONDecoder().decode(JSONValue.self, from: try #require(StubURLProtocol.lastBody(host: host, "PUT /api/v3/series/editor")))
        #expect(body == SeriesBulkEdit(monitored: false).body(ids: [1, 2]))
    }

    @Test func deleteBodyFlags() async throws {
        let host = uniqueHost()
        let client = SonarrClient(http: HTTPClient(session: StubURLProtocol.session()), connection: Connection(baseURL: URL(string: "https://\(host)/")!, apiKey: "k"))
        StubURLProtocol.route(host: host, ["DELETE /api/v3/series/editor": .json(Data(), status: 200)])
        for (files, exclude) in [(false, false), (true, true)] {
            try await client.deleteSeries(ids: [1, 2], deleteFiles: files, addImportListExclusion: exclude)
            let body = try JSONDecoder().decode(JSONValue.self, from: try #require(StubURLProtocol.lastBody(host: host, "DELETE /api/v3/series/editor")))
            #expect(body == .object([
                "seriesIds": .array([.number(1), .number(2)]), "deleteFiles": .bool(files), "addImportListExclusion": .bool(exclude),
            ]))
        }
    }
}

@MainActor
@Suite struct SeriesMassEditModelTests {
    let fake = FakeSonarr()

    func loaded() async -> SeriesLibraryModel {
        await fake.set(series: [Series(id: 1, title: "Alpha"), Series(id: 2, title: "Beta"), Series(id: 3, title: "Alpine")])
        let model = SeriesLibraryModel(client: fake)
        await model.load()
        return model
    }

    @Test func selectAllUsesVisible() async {
        let model = await loaded()
        model.query = "alp"
        model.selectAllVisible()
        #expect(model.selection.ids == [sid(1), sid(3)])
        model.query = ""
        #expect(model.selectedSeries.map(\.item.id) == [1, 3])
    }

    @Test func reloadPrunesSelection() async {
        let model = await loaded()
        model.selection = ItemSelection(isSelecting: true, ids: [sid(1), sid(2)])
        await fake.set(series: [Series(id: 2, title: "Beta")])
        await model.load()
        #expect(model.selection.ids == [sid(2)])
        #expect(model.selection.isSelecting)
    }

    @Test func editSuccessEndsSelectionAndReloads() async throws {
        let model = await loaded()
        model.selection = ItemSelection(isSelecting: true, ids: [sid(2), sid(1)])
        #expect(await model.bulkEdit(SeriesBulkEdit(monitored: true)) == BulkOutcome(succeeded: 2))
        let calls = await fake.calls
        let index = try #require(calls.firstIndex(of: "edit-series/[1, 2]"))
        #expect(calls[index...].contains("series"))
        #expect(!model.selection.isSelecting)
    }

    @Test func editFailureKeepsSelection() async throws {
        let model = await loaded()
        model.selection = ItemSelection(isSelecting: true, ids: [sid(1)])
        await fake.set(failure: .notFound)
        #expect(await model.bulkEdit(SeriesBulkEdit(monitored: true))?.isFailure == true)
        #expect(model.lastActionError == .notFound)
        #expect(model.selection.ids == [sid(1)])
        #expect(model.selection.isSelecting)
    }

    @Test func deleteSendsFlagsAndReloads() async throws {
        let model = await loaded()
        model.selection = ItemSelection(isSelecting: true, ids: [sid(3)])
        #expect(await model.bulkDelete(deleteFiles: true, addImportListExclusion: false) == BulkOutcome(succeeded: 1))
        let calls = await fake.calls
        let index = try #require(calls.firstIndex(of: "delete-series/[3]/true/false"))
        #expect(calls[index...].contains("series"))
    }

    @Test func emptySelectionSendsNothing() async {
        let model = await loaded()
        model.selection = ItemSelection(isSelecting: true)
        #expect(await model.bulkEdit(SeriesBulkEdit(monitored: true)) == BulkOutcome(succeeded: 0))
        #expect(await model.bulkDelete(deleteFiles: false, addImportListExclusion: false) == BulkOutcome(succeeded: 0))
        let calls = await fake.calls
        #expect(!calls.contains { $0.hasPrefix("edit-series") || $0.hasPrefix("delete-series") })
    }

    @Test func secondBulkWhileRunningSendsNothing() async {
        let model = await loaded()
        model.selection = ItemSelection(isSelecting: true, ids: [sid(1)])
        await fake.set(holdBulk: true)
        let first = Task { await model.bulkEdit(SeriesBulkEdit(monitored: true)) }
        while !(await fake.hasHeldBulk) { await Task.yield() }
        #expect(model.isBulkRunning)
        #expect(await model.bulkEdit(SeriesBulkEdit(monitored: false)) == nil)
        await fake.releaseBulk()
        #expect(await first.value?.isFailure == false)
        #expect(!model.isBulkRunning)
        #expect((await fake.calls).filter { $0.hasPrefix("edit-series") }.count == 1)
    }

    @Test func editFailureReloads() async throws {
        let model = await loaded()
        model.selection = ItemSelection(isSelecting: true, ids: [sid(1)])
        await fake.set(failure: .notFound)
        _ = await model.bulkEdit(SeriesBulkEdit(monitored: true))
        let calls = await fake.calls
        let index = try #require(calls.firstIndex(of: "edit-series/[1]"))
        #expect(calls[index...].contains("series"))
        #expect(model.selection.isSelecting)
    }

    @Test func selectAllKeepsHiddenPick() async {
        let model = await loaded()
        model.selection = ItemSelection(isSelecting: true, ids: [sid(2)])
        model.query = "alp"
        model.selectAllVisible()
        #expect(model.selection.ids == [sid(1), sid(2), sid(3)])
    }
}
