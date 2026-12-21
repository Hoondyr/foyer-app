import Core
import Foundation
import LibraryManagerCore
import TestSupport
import Testing
@testable import SonarrCore

@Suite struct SonarrClientTests {
    let host = uniqueHost()
    var client: SonarrClient {
        SonarrClient(
            http: HTTPClient(session: StubURLProtocol.session()),
            connection: Connection(baseURL: URL(string: "https://\(host)/sonarr/")!, apiKey: "k")
        )
    }

    func load(_ name: String) throws -> Data { try fixture(name, in: .module) }

    func body(_ key: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: try #require(StubURLProtocol.lastBody(host: host, key)))
    }

    @Test func decodesSeriesFixture() async throws {
        StubURLProtocol.route(host: host, ["GET /sonarr/api/v3/series": .json(try load("series"))])
        let series = try await client.series()
        #expect(series.count == 2)
        let expanse = try #require(series.first)
        #expect(expanse.title == "The Expanse")
        #expect(expanse.statistics?.episodeFileCount == 10)
        #expect(expanse.statistics?.sizeOnDisk == 21_474_836_480)
        #expect(expanse.seasons.count == 2)
        let brandNew = series[1]
        #expect(brandNew.statistics == nil)
        #expect(brandNew.images.isEmpty)
        #expect(brandNew.nextAiring != nil)
    }

    @Test func decodesUnknownStatus() async throws {
        StubURLProtocol.route(host: host, ["GET /sonarr/api/v3/series": .json(try load("series"))])
        let series = try await client.series()
        #expect(series[0].status == .ended)
        #expect(series[1].status == .unknown)
    }

    @Test func updateMonitoredPreservesUnknownFields() async throws {
        StubURLProtocol.route(host: host, [
            "GET /sonarr/api/v3/series/1": .json(try load("series-1")),
            "PUT /sonarr/api/v3/series/1": .json(try load("series-1")),
        ])
        try await client.setSeriesMonitored(id: 1, false)
        let sent = try body("PUT /sonarr/api/v3/series/1")
        #expect(sent["monitored"] == .bool(false))
        #expect(sent["tags"] == .array([.number(2)]))
        #expect(sent["languageProfileId"] == .number(1))
        #expect(sent["path"] == .string("/tv/The Expanse"))
    }

    @Test func setSeasonMonitoredChangesOnlyThatSeason() async throws {
        StubURLProtocol.route(host: host, [
            "GET /sonarr/api/v3/series/1": .json(try load("series-1")),
            "PUT /sonarr/api/v3/series/1": .json(try load("series-1")),
        ])
        try await client.setSeasonMonitored(seriesID: 1, season: 2, false)
        let sent = try body("PUT /sonarr/api/v3/series/1")
        #expect(sent["seasons"]?[0]?["monitored"] == .bool(false))
        #expect(sent["seasons"]?[1]?["monitored"] == .bool(true))
        #expect(sent["seasons"]?[2]?["monitored"] == .bool(false))
        #expect(sent["monitored"] == .bool(true))
    }

    @Test func setEpisodesMonitoredUsesMonitorEndpoint() async throws {
        StubURLProtocol.route(host: host, ["PUT /sonarr/api/v3/episode/monitor": .json(Data("[]".utf8))])
        try await client.setEpisodesMonitored(ids: [11, 12], true)
        let sent = try body("PUT /sonarr/api/v3/episode/monitor")
        #expect(sent["episodeIds"] == .array([.number(11), .number(12)]))
        #expect(sent["monitored"] == .bool(true))
    }

    @Test func addSendsLookupPlusOptions() async throws {
        StubURLProtocol.route(host: host, [
            "GET /sonarr/api/v3/series/lookup": .json(try load("lookup")),
            "POST /sonarr/api/v3/series": .json(try load("series-1"), status: 201),
        ])
        let results = try await client.lookup(term: "andor")
        let andor = try #require(results.first { $0.tvdbId == 393_189 })
        let added = try await client.add(andor, qualityProfileID: 4, rootFolderPath: "/tv/", monitor: .future, seasonFolder: true, searchNow: true)
        #expect(added.id == 1)

        let sent = try body("POST /sonarr/api/v3/series")
        #expect(sent["tvdbId"] == .number(393_189))
        #expect(sent["title"] == .string("Andor"))
        #expect(sent["titleSlug"] == .string("andor"))
        #expect(sent["qualityProfileId"] == .number(4))
        #expect(sent["rootFolderPath"] == .string("/tv/"))
        #expect(sent["monitored"] == .bool(true))
        #expect(sent["seasonFolder"] == .bool(true))
        #expect(sent["addOptions"]?["monitor"] == .string("future"))
        #expect(sent["addOptions"]?["searchForMissingEpisodes"] == .bool(true))
    }

    @Test func lookupMarksExistingSeries() async throws {
        StubURLProtocol.route(host: host, ["GET /sonarr/api/v3/series/lookup": .json(try load("lookup"))])
        let results = try await client.lookup(term: "the expanse")
        #expect(results.map(\.existingID) == [5, nil])
        let query = StubURLProtocol.requests(for: host).last?.url?.query ?? ""
        #expect(query.contains("term=the%20expanse"))
    }

    @Test func calendarSendsUTCRange() async throws {
        StubURLProtocol.route(host: host, ["GET /sonarr/api/v3/calendar": .json(try load("calendar"))])
        let start = try Date("2026-12-08T00:00:00Z", strategy: .iso8601)
        let end = try Date("2027-01-07T00:00:00Z", strategy: .iso8601)
        let episodes = try await client.calendar(start: start, end: end)
        #expect(episodes.first?.series?.title == "Brand New Show")

        let url = try #require(StubURLProtocol.requests(for: host).last?.url)
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let query = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
        #expect(query["start"] == "2026-12-08T00:00:00Z")
        #expect(query["end"] == "2027-01-07T00:00:00Z")
        #expect(query["includeSeries"] == "true")
    }

    @Test func searchSeriesPostsCommand() async throws {
        StubURLProtocol.route(host: host, ["POST /sonarr/api/v3/command": .json(Data("{}".utf8), status: 201)])
        try await client.searchSeries(id: 1)
        #expect(try body("POST /sonarr/api/v3/command") == .object(["name": .string("SeriesSearch"), "seriesId": .number(1)]))
    }

    @Test func searchSeasonAndEpisodesPostCommands() async throws {
        StubURLProtocol.route(host: host, ["POST /sonarr/api/v3/command": .json(Data("{}".utf8), status: 201)])
        try await client.searchSeason(seriesID: 1, season: 2)
        #expect(try body("POST /sonarr/api/v3/command") == .object(["name": .string("SeasonSearch"), "seriesId": .number(1), "seasonNumber": .number(2)]))
        try await client.searchEpisodes(ids: [11])
        #expect(try body("POST /sonarr/api/v3/command") == .object(["name": .string("EpisodeSearch"), "episodeIds": .array([.number(11)])]))
    }

    @Test func episodesAndFilesDecode() async throws {
        StubURLProtocol.route(host: host, [
            "GET /sonarr/api/v3/episode": .json(try load("episode")),
            "GET /sonarr/api/v3/episodefile": .json(try load("episodefile")),
        ])
        let episodes = try await client.episodes(seriesID: 1)
        #expect(episodes.count == 3)
        #expect(episodes[2].airDateUtc == nil)
        let files = try await client.episodeFiles(seriesID: 1)
        #expect(files.first?.qualityName == "Bluray-1080p")
        #expect(files.first?.size == 2_254_857_830)
    }

    @Test func deleteSeriesPassesDeleteFiles() async throws {
        StubURLProtocol.route(host: host, ["DELETE /sonarr/api/v3/series/1": .json(Data())])
        try await client.deleteSeries(id: 1, deleteFiles: true)
        #expect(StubURLProtocol.requests(for: host).last?.url?.query == "deleteFiles=true")
    }

    @Test func queueProfilesFoldersAndStatusDecode() async throws {
        StubURLProtocol.route(host: host, [
            "GET /sonarr/api/v3/queue": .json(try load("queue")),
            "GET /sonarr/api/v3/qualityprofile": .json(try load("qualityprofile")),
            "GET /sonarr/api/v3/rootfolder": .json(try load("rootfolder")),
            "GET /sonarr/api/v3/system/status": .json(try load("system-status")),
        ])
        let queue = try await client.queue()
        #expect(queue.count == 2)
        #expect(queue[0].episode?.episodeNumber == 2)
        #expect(queue[1].statusMessages.first?.messages == ["No files found are eligible for import"])
        #expect(try await client.qualityProfiles().map(\.name) == ["HD-1080p", "Ultra-HD"])
        #expect(try await client.rootFolders().first?.freeSpace == 1_099_511_627_776)
        #expect(try await client.status().version == "4.0.11.2680")
    }

    @Test func manualImporterUsesLibrary() async throws {
        StubURLProtocol.route(host: host, [
            "GET /sonarr/api/v3/series": .json(try load("series")),
            "GET /sonarr/api/v3/episode": .json(try load("episode")),
        ])
        let importer = client.manualImporter()
        #expect(importer.kind == .series)
        let choices = try await importer.mediaChoices()
        #expect(choices.map(\.title) == ["Brand New Show", "The Expanse"])
        #expect(choices.map(\.year) == [2027, 2015])
        let episodes = try await importer.episodes(seriesID: 1)
        #expect(episodes.count == 3)
        #expect(episodes[0].title == "Dulcinea")
        #expect(episodes[0].hasFile)
    }

    /// The web UI shows downloads the server couldn't match to a series; the API hides them unless asked.
    @Test func queueIncludesUnmatchedDownloads() async throws {
        StubURLProtocol.route(host: host, ["GET /sonarr/api/v3/queue": .json(try load("queue"))])
        _ = try await client.queue()
        let query = try #require(StubURLProtocol.requests(for: host).last?.url?.query)
        #expect(query.contains("includeUnknownSeriesItems=true"))
    }

    @Test func deleteOneEpisodeFile() async throws {
        StubURLProtocol.route(host: host, ["DELETE /sonarr/api/v3/episodefile/5": .json(Data())])
        try await client.deleteEpisodeFiles(ids: [5])
        let request = try #require(StubURLProtocol.requests(for: host).last)
        #expect(request.httpMethod == "DELETE")
        #expect(request.url?.path == "/sonarr/api/v3/episodefile/5")
        #expect(StubURLProtocol.lastBody(host: host, "DELETE /sonarr/api/v3/episodefile/5")?.isEmpty ?? true)
    }

    @Test func deleteSeveralEpisodeFiles() async throws {
        StubURLProtocol.route(host: host, ["DELETE /sonarr/api/v3/episodefile/bulk": .json(Data())])
        try await client.deleteEpisodeFiles(ids: [5, 6])
        #expect(try body("DELETE /sonarr/api/v3/episodefile/bulk") == .object(["episodeFileIds": .array([.number(5), .number(6)])]))
    }

    @Test func deleteNoEpisodeFilesSendsNothing() async throws {
        try await client.deleteEpisodeFiles(ids: [])
        #expect(StubURLProtocol.requests(for: host).isEmpty)
    }

    @Test func renamePreviewQueriesSeries() async throws {
        StubURLProtocol.route(host: host, ["GET /sonarr/api/v3/rename": .json(Data(#"[{"episodeFileId":4,"existingPath":"a","newPath":"b"}]"#.utf8))])
        let previews = try await client.renamePreview(seriesID: 1)
        #expect(previews.map(\.id) == [4])
        #expect(StubURLProtocol.requests(for: host).last?.url?.query == "seriesId=1")
    }

    @Test func renameSendsCommandWithFiles() async throws {
        StubURLProtocol.route(host: host, ["POST /sonarr/api/v3/command": .json(Data(#"{"id":31}"#.utf8), status: 201)])
        let id = try await client.renameFiles(seriesID: 1, fileIDs: [4, 5])
        #expect(id == 31)
        #expect(try body("POST /sonarr/api/v3/command") == .object([
            "name": .string("RenameFiles"), "seriesId": .number(1), "files": .array([.number(4), .number(5)]),
        ]))
    }

    @Test func renameWithNoneSelectedSendsNothing() async throws {
        StubURLProtocol.route(host: host, [:])
        let id = try await client.renameFiles(seriesID: 1, fileIDs: [])
        #expect(id == nil)
        #expect(StubURLProtocol.requests(for: host).isEmpty)
    }

    @Test func refreshSendsCommand() async throws {
        StubURLProtocol.route(host: host, ["POST /sonarr/api/v3/command": .json(Data(#"{"id":32}"#.utf8), status: 201)])
        #expect(try await client.refreshSeries(id: 1) == 32)
        #expect(try body("POST /sonarr/api/v3/command") == .object(["name": .string("RefreshSeries"), "seriesId": .number(1)]))
    }

    /// The series screen asks for its own downloads only; the answer is a bare list.
    @Test func queueDetailsForOneSeries() async throws {
        let json = #"[{"id": 7, "seriesId": 1, "episodeId": 12, "status": "downloading", "size": 100, "sizeleft": 40, "statusMessages": []}]"#
        StubURLProtocol.route(host: host, ["GET /sonarr/api/v3/queue/details": .json(Data(json.utf8))])
        let records = try await client.queueDetails(seriesID: 1)
        #expect(records.map(\.episodeId) == [12])
        let items = URLComponents(url: try #require(StubURLProtocol.requests(for: host).last?.url), resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(items.contains(URLQueryItem(name: "seriesId", value: "1")))
        #expect(items.count == 1)
    }

    /// The web UI's Queue refresh button.
    @Test func refreshMonitoredDownloadsCommand() async throws {
        StubURLProtocol.route(host: host, ["POST /sonarr/api/v3/command": .json(Data(#"{"id": 9}"#.utf8))])
        #expect(try await client.refreshMonitoredDownloads() == 9)
        #expect(try body("POST /sonarr/api/v3/command") == .object(["name": .string("RefreshMonitoredDownloads")]))
    }
}
