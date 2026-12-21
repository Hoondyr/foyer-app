import Core
import Foundation
import LibraryManagerCore
import TestSupport
import Testing
@testable import RadarrCore

@Suite struct MovieBulkEditBodyTests {
    func client(_ host: String) -> RadarrClient {
        RadarrClient(http: HTTPClient(session: StubURLProtocol.session()), connection: Connection(baseURL: URL(string: "https://\(host)/")!, apiKey: "k"))
    }

    @Test func bodyHasOnlyChangedFields() {
        let body = MovieBulkEdit(minimumAvailability: .inCinemas).body(ids: [7])
        #expect(body == .object(["movieIds": .array([.number(7)]), "minimumAvailability": .string("inCinemas")]))
    }

    @Test func tagsAndRootFolder() {
        let body = MovieBulkEdit(rootFolderPath: "/m2", moveFiles: false, tags: [1], applyTags: .remove).body(ids: [7])
        #expect(body["rootFolderPath"] == .string("/m2"))
        #expect(body["moveFiles"] == .bool(false))
        #expect(body["applyTags"] == .string("remove"))
    }

    @Test func editSendsPut() async throws {
        let host = uniqueHost()
        StubURLProtocol.route(host: host, ["PUT /api/v3/movie/editor": .json(Data("[]".utf8), status: 202)])
        try await client(host).editMovies(ids: [7, 8], MovieBulkEdit(monitored: true))
        let body = try JSONDecoder().decode(JSONValue.self, from: try #require(StubURLProtocol.lastBody(host: host, "PUT /api/v3/movie/editor")))
        #expect(body == MovieBulkEdit(monitored: true).body(ids: [7, 8]))
    }

    @Test func radarrDeleteUsesImportExclusionKey() async throws {
        let host = uniqueHost()
        StubURLProtocol.route(host: host, ["DELETE /api/v3/movie/editor": .json(Data(), status: 200)])
        try await client(host).deleteMovies(ids: [7], deleteFiles: true, addImportExclusion: true)
        let body = try JSONDecoder().decode(JSONValue.self, from: try #require(StubURLProtocol.lastBody(host: host, "DELETE /api/v3/movie/editor")))
        #expect(body == .object(["movieIds": .array([.number(7)]), "deleteFiles": .bool(true), "addImportExclusion": .bool(true)]))
    }
}

@MainActor
@Suite struct MovieMassEditModelTests {
    let fake = FakeRadarr()

    func loaded() async -> MovieLibraryModel {
        await fake.set(movies: [Movie(id: 7, title: "Dune"), Movie(id: 8, title: "Alien")])
        let model = MovieLibraryModel(client: fake)
        await model.load()
        return model
    }

    @Test func editSuccessEndsSelectionAndReloads() async throws {
        let model = await loaded()
        model.selection = ItemSelection(isSelecting: true, ids: [sid(8), sid(7)])
        #expect(await model.bulkEdit(MovieBulkEdit(monitored: false)) == BulkOutcome(succeeded: 2))
        let calls = await fake.calls
        let index = try #require(calls.firstIndex(of: "edit-movies/[7, 8]"))
        #expect(calls[index...].contains("movies"))
        #expect(!model.selection.isSelecting)
    }

    @Test func editFailureKeepsSelection() async {
        let model = await loaded()
        model.selection = ItemSelection(isSelecting: true, ids: [sid(7)])
        await fake.set(failure: .notFound)
        #expect(await model.bulkEdit(MovieBulkEdit(monitored: false))?.isFailure == true)
        #expect(model.lastActionError == .notFound)
        #expect(model.selection.ids == [sid(7)])
    }

    @Test func deleteSendsFlags() async throws {
        let model = await loaded()
        model.selection = ItemSelection(isSelecting: true, ids: [sid(8)])
        #expect(await model.bulkDelete(deleteFiles: false, addImportExclusion: true) == BulkOutcome(succeeded: 1))
        #expect((await fake.calls).contains("delete-movies/[8]/false/true"))
    }

    @Test func selectAllAndPrune() async {
        let model = await loaded()
        model.query = "dun"
        model.selectAllVisible()
        #expect(model.selectedMovies.map(\.item.id) == [7])
        await fake.set(movies: [Movie(id: 8, title: "Alien")])
        await model.load()
        #expect(model.selection.ids.isEmpty)
    }

    @Test func secondBulkWhileRunningSendsNothing() async {
        let model = await loaded()
        model.selection = ItemSelection(isSelecting: true, ids: [sid(7)])
        await fake.set(holdBulk: true)
        let first = Task { await model.bulkEdit(MovieBulkEdit(monitored: true)) }
        while !(await fake.hasHeldBulk) { await Task.yield() }
        #expect(model.isBulkRunning)
        #expect(await model.bulkEdit(MovieBulkEdit(monitored: false)) == nil)
        await fake.releaseBulk()
        #expect(await first.value?.isFailure == false)
        #expect(!model.isBulkRunning)
        #expect((await fake.calls).filter { $0.hasPrefix("edit-movies") }.count == 1)
    }

    @Test func editFailureReloads() async throws {
        let model = await loaded()
        model.selection = ItemSelection(isSelecting: true, ids: [sid(7)])
        await fake.set(failure: .notFound)
        _ = await model.bulkEdit(MovieBulkEdit(monitored: true))
        let calls = await fake.calls
        let index = try #require(calls.firstIndex(of: "edit-movies/[7]"))
        #expect(calls[index...].contains("movies"))
        #expect(model.selection.isSelecting)
    }

    @Test func selectAllKeepsHiddenPick() async {
        let model = await loaded()
        model.selection = ItemSelection(isSelecting: true, ids: [sid(8)])
        model.query = "dun"
        model.selectAllVisible()
        #expect(model.selection.ids == [sid(7), sid(8)])
    }
}
