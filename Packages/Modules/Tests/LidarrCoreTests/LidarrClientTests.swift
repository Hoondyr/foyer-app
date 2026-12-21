import Core
import Foundation
import LibraryManagerCore
import TestSupport
import Testing
@testable import LidarrCore

@Suite struct LidarrClientTests {
    let host = uniqueHost()
    var client: LidarrClient {
        LidarrClient(
            http: HTTPClient(session: StubURLProtocol.session()),
            connection: Connection(baseURL: URL(string: "https://\(host)/lidarr/")!, apiKey: "k")
        )
    }

    func load(_ name: String) throws -> Data { try fixture(name, in: .module) }

    func body(_ key: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: try #require(StubURLProtocol.lastBody(host: host, key)))
    }

    func query() -> [String: String] {
        let url = StubURLProtocol.requests(for: host).last?.url
        let items = url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? []
        return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
    }

    @Test func allCallsUseV1() async throws {
        StubURLProtocol.route(host: host, [
            "GET /lidarr/api/v1/artist": .json(try load("artist")),
            "GET /lidarr/api/v1/album": .json(try load("album")),
            "GET /lidarr/api/v1/album/3": .json(try load("album-3")),
            "GET /lidarr/api/v1/track": .json(try load("track")),
            "GET /lidarr/api/v1/qualityprofile": .json(try load("qualityprofile")),
            "GET /lidarr/api/v1/metadataprofile": .json(try load("metadataprofile")),
            "GET /lidarr/api/v1/rootfolder": .json(try load("rootfolder")),
            "GET /lidarr/api/v1/system/status": .json(try load("system-status")),
        ])
        #expect(try await client.artists().count == 2)
        #expect(try await client.albums(artistID: 1).count == 3)
        #expect(query()["artistId"] == "1")
        #expect(try await client.album(id: 3).artist?.artistName == "Björk")
        #expect(try await client.tracks(albumID: 3).count == 3)
        #expect(query()["albumId"] == "3")
        #expect(try await client.qualityProfiles().map(\.name) == ["Any", "Lossless"])
        #expect(try await client.metadataProfiles().map(\.name) == ["Standard", "Everything"])
        #expect(try await client.rootFolders().first?.path == "/music")
        #expect(try await client.status().version == "2.9.6.4552")
    }

    @Test func setArtistMonitoredPreservesUnknownFields() async throws {
        StubURLProtocol.route(host: host, [
            "GET /lidarr/api/v1/artist/1": .json(try load("artist-1")),
            "PUT /lidarr/api/v1/artist/1": .json(try load("artist-1")),
        ])
        try await client.setArtistMonitored(id: 1, false)
        let sent = try body("PUT /lidarr/api/v1/artist/1")
        #expect(sent["monitored"] == .bool(false))
        #expect(sent["links"] != nil)
        #expect(sent["members"] == .array([]))
        #expect(sent["metadataProfileId"] == .number(1))
        #expect(sent["path"] == .string("/music/Björk"))
    }

    @Test func setAlbumsMonitoredSendsIDs() async throws {
        StubURLProtocol.route(host: host, ["PUT /lidarr/api/v1/album/monitor": .json(Data("[]".utf8))])
        try await client.setAlbumsMonitored(ids: [3, 4], true)
        let sent = try body("PUT /lidarr/api/v1/album/monitor")
        #expect(sent["albumIds"] == .array([.number(3), .number(4)]))
        #expect(sent["monitored"] == .bool(true))
    }

    @Test func commands() async throws {
        StubURLProtocol.route(host: host, ["POST /lidarr/api/v1/command": .json(try load("command"))])
        #expect(try await client.searchAlbums(ids: [3]) == 321)
        #expect(try body("POST /lidarr/api/v1/command") == .object(["name": .string("AlbumSearch"), "albumIds": .array([.number(3)])]))
        #expect(try await client.searchArtist(id: 1) == 321)
        #expect(try body("POST /lidarr/api/v1/command") == .object(["name": .string("ArtistSearch"), "artistId": .number(1)]))
        #expect(try await client.refreshArtist(id: 1) == 321)
        #expect(try body("POST /lidarr/api/v1/command") == .object(["name": .string("RefreshArtist"), "artistId": .number(1)]))
    }

    @Test func noAlbumsSendsNoSearch() async throws {
        #expect(try await client.searchAlbums(ids: []) == nil)
        #expect(StubURLProtocol.requests(for: host).isEmpty)
    }

    @Test func addSendsLookupWithOptions() async throws {
        StubURLProtocol.route(host: host, [
            "GET /lidarr/api/v1/artist/lookup": .json(try load("lookup")),
            "POST /lidarr/api/v1/artist": .json(try load("artist-1")),
        ])
        let results = try await client.lookup(term: "sigur ros")
        #expect(query()["term"] == "sigur ros")
        #expect(results.count == 2)
        #expect(results[0].existingID == nil)
        #expect(results[0].disambiguation == "Icelandic band")
        #expect(results[1].existingID == 4)
        #expect(results[1].disambiguation == nil)
        let options = ArtistAddOptions(
            qualityProfileID: 2, metadataProfileID: 1, rootFolderPath: "/music", monitor: .latest,
            monitorNewItems: .new, tags: [5], searchNow: false
        )
        _ = try await client.add(results[0], options: options)
        let sent = try body("POST /lidarr/api/v1/artist")
        #expect(sent["foreignArtistId"] == .string("f6f2"))
        #expect(sent["artistName"] == .string("Sigur Rós"))
        #expect(sent["genres"] == .array([.string("Post-Rock")]))
        #expect(sent["qualityProfileId"] == .number(2))
        #expect(sent["metadataProfileId"] == .number(1))
        #expect(sent["rootFolderPath"] == .string("/music"))
        #expect(sent["monitored"] == .bool(true))
        #expect(sent["monitorNewItems"] == .string("new"))
        #expect(sent["tags"] == .array([.number(5)]))
        #expect(sent["addOptions"] == .object(["monitor": .string("latest"), "searchForMissingAlbums": .bool(false)]))
    }

    @Test func addWithNoneIsUnmonitored() async throws {
        StubURLProtocol.route(host: host, [
            "GET /lidarr/api/v1/artist/lookup": .json(try load("lookup")),
            "POST /lidarr/api/v1/artist": .json(try load("artist-1")),
        ])
        let lookup = try #require(try await client.lookup(term: "x").first)
        let options = ArtistAddOptions(qualityProfileID: 2, metadataProfileID: 1, rootFolderPath: "/music", monitor: .none, monitorNewItems: .none, searchNow: true)
        _ = try await client.add(lookup, options: options)
        let sent = try body("POST /lidarr/api/v1/artist")
        #expect(sent["monitored"] == .bool(false))
        #expect(sent["addOptions"]?["searchForMissingAlbums"] == .bool(true))
    }

    @Test func deleteArtistQuery() async throws {
        StubURLProtocol.route(host: host, ["DELETE /lidarr/api/v1/artist/1": .json(Data())])
        try await client.deleteArtist(id: 1, deleteFiles: true, addImportListExclusion: false)
        #expect(StubURLProtocol.requests(for: host).last?.url?.query == "deleteFiles=true&addImportListExclusion=false")
    }

    @Test func calendarQuery() async throws {
        StubURLProtocol.route(host: host, ["GET /lidarr/api/v1/calendar": .json(try load("calendar"))])
        let start = try Date("2026-12-08T00:00:00Z", strategy: .iso8601)
        let albums = try await client.calendar(start: start, end: start.addingTimeInterval(86_400))
        #expect(albums.count == 3)
        let sent = query()
        #expect(sent["start"] == "2026-12-08T00:00:00Z")
        #expect(sent["end"] == "2026-12-09T00:00:00Z")
        #expect(sent["includeArtist"] == "true")
        #expect(sent["unmonitored"] == "false")
    }

    @Test func queueQuery() async throws {
        StubURLProtocol.route(host: host, ["GET /lidarr/api/v1/queue": .json(try load("queue"))])
        #expect(try await client.queue().count == 2)
        let sent = query()
        #expect(sent["includeArtist"] == "true")
        #expect(sent["includeAlbum"] == "true")
        #expect(sent["includeUnknownArtistItems"] == "true")
        #expect(sent["pageSize"] == "500")
    }

    @Test func removeQueueUsesV1() async throws {
        StubURLProtocol.route(host: host, ["DELETE /lidarr/api/v1/queue/77": .json(Data())])
        try await client.removeQueueItem(id: 77, blocklist: true)
        #expect(query()["blocklist"] == "true")
    }

    @Test func historyQueries() async throws {
        StubURLProtocol.route(host: host, [
            "GET /lidarr/api/v1/history": .json(try load("history")),
            "GET /lidarr/api/v1/history/artist": .json(try load("history-artist")),
            "POST /lidarr/api/v1/history/failed/501": .json(Data()),
        ])
        let page = try await client.history(page: 2, pageSize: 50, eventTypes: [3])
        #expect(page.records.count == 2)
        var sent = query()
        #expect(sent["page"] == "2")
        #expect(sent["eventType"] == "3")
        #expect(sent["includeArtist"] == "true")
        #expect(sent["includeAlbum"] == "true")
        #expect(sent["includeTrack"] == "true")
        #expect(sent["sortKey"] == "date")
        _ = try await client.history(artistID: 1, albumID: 7)
        sent = query()
        #expect(sent["artistId"] == "1")
        #expect(sent["albumId"] == "7")
        _ = try await client.history(artistID: 1, albumID: nil)
        #expect(query()["albumId"] == nil)
        try await client.markHistoryFailed(id: 501)
        #expect(StubURLProtocol.requests(for: host).last?.url?.path == "/lidarr/api/v1/history/failed/501")
    }

    @Test func updateArtistMovesFilesAndSendsOnlyChanges() async throws {
        StubURLProtocol.route(host: host, [
            "GET /lidarr/api/v1/artist/1": .json(try load("artist-1")),
            "PUT /lidarr/api/v1/artist/1": .json(try load("artist-1")),
        ])
        var draft = ArtistEditDraft(artist: Artist(id: 1, artistName: "Björk", path: "/music/Björk", qualityProfileId: 2, metadataProfileId: 1, tags: [3]))
        draft.path = "/music2/Björk"
        try await client.updateArtist(id: 1, draft, moveFiles: true)
        #expect(query()["moveFiles"] == "true")
        let sent = try body("PUT /lidarr/api/v1/artist/1")
        #expect(sent["path"] == .string("/music2/Björk"))
        #expect(sent["links"] != nil)
        #expect(sent["monitored"] == .bool(true))
    }

    @Test func tagsUseV1() async throws {
        StubURLProtocol.route(host: host, [
            "GET /lidarr/api/v1/tag": .json(Data(#"[{"id":1,"label":"jazz"}]"#.utf8)),
            "POST /lidarr/api/v1/tag": .json(Data(#"{"id":2,"label":"kids"}"#.utf8)),
        ])
        #expect(try await client.tags().map(\.label) == ["jazz"])
        #expect(try await client.createTag(label: "kids").id == 2)
    }

    /// The artist and album screens ask for the artist's downloads only; the answer is a bare list.
    @Test func queueDetailsForOneArtist() async throws {
        let json = #"[{"id": 7, "artistId": 2, "albumId": 30, "status": "downloading", "size": 100, "sizeleft": 50, "statusMessages": []}]"#
        StubURLProtocol.route(host: host, ["GET /lidarr/api/v1/queue/details": .json(Data(json.utf8))])
        let records = try await client.queueDetails(artistID: 2)
        #expect(records.map(\.albumId) == [30])
        let sent = query()
        #expect(sent["artistId"] == "2")
        #expect(sent["includeAlbum"] == "false")
    }

    @Test func refreshMonitoredDownloadsUsesV1() async throws {
        StubURLProtocol.route(host: host, ["POST /lidarr/api/v1/command": .json(Data(#"{"id": 9}"#.utf8))])
        #expect(try await client.refreshMonitoredDownloads() == 9)
    }
}
