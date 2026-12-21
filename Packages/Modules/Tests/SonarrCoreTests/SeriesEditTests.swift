import Core
import Foundation
import LibraryManagerCore
import TestSupport
import Testing
@testable import SonarrCore

@Suite struct SeriesEditTests {
    func series(_ json: String) throws -> Series { try JSONDecoder.server.decode(Series.self, from: Data(json.utf8)) }
    func raw(_ json: String) throws -> JSONValue { try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8)) }

    let full = #"{"id":1,"title":"Show","monitored":true,"qualityProfileId":2,"seriesType":"standard","seasonFolder":true,"path":"/tv/Show","tags":[3,1],"monitorNewItems":"all","titleSlug":"show","alternateTitles":[{"title":"x"}]}"#

    @Test func decodesEditFields() throws {
        let s = try JSONDecoder.server.decode(Series.self, from: fixture("series-1", in: .module))
        #expect(s.path == "/tv/The Expanse")
        #expect(s.seriesType == .anime)
        #expect(s.seasonFolder)
        #expect(s.tags == [2])
        #expect(s.titleSlug == "the-expanse")
        #expect(s.monitorNewItems == NewSeasonMonitoring.none)
    }

    @Test func missingEditFieldsUseDefaults() throws {
        let s = try series(#"{"id":1,"title":"Show","seriesType":"weird"}"#)
        #expect(s.seriesType == .standard)
        #expect(s.seasonFolder)
        #expect(s.tags == [])
        #expect(s.path == nil)
        #expect(s.monitorNewItems == .all)
    }

    @Test func untouchedDraftIsEmpty() throws {
        let draft = SeriesEditDraft(series: try series(full))
        #expect(draft.isEmpty)
        #expect(!draft.pathChanged)
        #expect(draft.apply(to: try raw(full)) == (try raw(full)))
    }

    @Test func applyWritesOnlyChangedKeys() throws {
        var draft = SeriesEditDraft(series: try series(full))
        draft.seriesType = .anime
        #expect(!draft.isEmpty)
        var result = draft.apply(to: try raw(full))
        #expect(result["seriesType"] == .string("anime"))
        result["seriesType"] = .string("standard")
        #expect(result == (try raw(full)))
    }

    @Test func everyFieldWritten() throws {
        var draft = SeriesEditDraft(series: try series(full))
        draft.monitored = false
        draft.monitorNewItems = .none
        draft.qualityProfileID = 5
        draft.seasonFolder = false
        let result = draft.apply(to: try raw(full))
        #expect(result["monitored"] == .bool(false))
        #expect(result["monitorNewItems"] == .string("none"))
        #expect(result["qualityProfileId"] == .number(5))
        #expect(result["seasonFolder"] == .bool(false))
    }

    @Test func tagsWrittenSorted() throws {
        var draft = SeriesEditDraft(series: try series(full))
        draft.tagIDs = [9, 1]
        #expect(draft.apply(to: try raw(full))["tags"] == .array([.number(1), .number(9)]))
    }

    @Test func untouchedPathSendsNoMove() throws {
        var draft = SeriesEditDraft(series: try series(full))
        draft.qualityProfileID = 5
        #expect(!draft.pathChanged)
        #expect(draft.apply(to: try raw(full))["path"] == .string("/tv/Show"))
        draft.path = "/tv2/Show"
        #expect(draft.pathChanged)
        #expect(draft.apply(to: try raw(full))["path"] == .string("/tv2/Show"))
    }

    @Test func updateSendsMoveFilesQuery() async throws {
        let host = uniqueHost()
        let client = SonarrClient(http: HTTPClient(session: StubURLProtocol.session()), connection: Connection(baseURL: URL(string: "https://\(host)/")!, apiKey: "k"))
        StubURLProtocol.route(host: host, [
            "GET /api/v3/series/1": .json(Data(full.utf8)),
            "PUT /api/v3/series/1": .json(Data("{}".utf8), status: 202),
        ])
        var draft = SeriesEditDraft(series: try series(full))
        draft.path = "/tv2/Show"
        try await client.updateSeries(id: 1, draft, moveFiles: true)
        let put = try #require(StubURLProtocol.requests(for: host).last)
        #expect(put.url?.query == "moveFiles=true")
        let body = try JSONDecoder().decode(JSONValue.self, from: try #require(StubURLProtocol.lastBody(host: host, "PUT /api/v3/series/1")))
        #expect(body["path"] == .string("/tv2/Show"))
        #expect(body["alternateTitles"] != nil)
    }
}

@MainActor
@Suite struct SeriesSaveTests {
    let fake = FakeSonarr()

    func loaded() async -> SeriesDetailModel {
        await fake.set(series: [Series(id: 1, title: "Show")])
        let model = SeriesDetailModel(seriesID: 1, client: fake)
        await model.load()
        return model
    }

    @Test func saveReloadsSeries() async throws {
        let model = await loaded()
        var draft = SeriesEditDraft(series: try #require(model.series.value))
        draft.seasonFolder.toggle()
        let saved = await model.save(draft, moveFiles: true)
        #expect(saved)
        let calls = await fake.calls
        let index = try #require(calls.firstIndex(of: "update-series/1/true"))
        #expect(calls[index...].contains("series/1"))
    }

    @Test func emptyDraftSendsNothing() async throws {
        let model = await loaded()
        let saved = await model.save(SeriesEditDraft(series: try #require(model.series.value)), moveFiles: false)
        #expect(saved)
        #expect(!(await fake.calls).contains { $0.hasPrefix("update-series") })
    }

    @Test func saveFailureReported() async throws {
        let model = await loaded()
        var draft = SeriesEditDraft(series: try #require(model.series.value))
        draft.seasonFolder.toggle()
        await fake.set(failure: .notFound)
        let saved = await model.save(draft, moveFiles: false)
        #expect(!saved)
        #expect(model.lastActionError == .notFound)
    }
}
