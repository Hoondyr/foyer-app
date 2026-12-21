import Core
import Foundation
import LibraryManagerCore
import TestSupport
import Testing
@testable import LidarrCore

/// 14b calls: files, rename, refresh, releases, Missing and the mass editor, all under api/v1.
@Suite struct LidarrClient14bTests {
    let host = uniqueHost()
    var client: LidarrClient {
        LidarrClient(
            http: HTTPClient(session: StubURLProtocol.session()),
            connection: Connection(baseURL: URL(string: "https://\(host)/")!, apiKey: "k")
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

    var command: Data { Data(#"{"id": 12}"#.utf8) }

    @Test func trackFilePaths() async throws {
        StubURLProtocol.route(host: host, ["GET /api/v1/trackfile": .json(try load("trackfile"))])
        let files = try await client.trackFiles(artistID: 3)
        #expect(files.map(\.id) == [11, 12])
        #expect(files[0].albumID == 7)
        #expect(query() == ["artistId": "3"])
        _ = try await client.trackFiles(albumID: 7)
        #expect(query() == ["albumId": "7"])
    }

    func file(_ id: Int, version: Int = 1) -> MediaFile {
        MediaFile(id: id, size: 1, qualityName: "FLAC", relativePath: nil, revision: FileRevision(version: version))
    }

    @Test func editSendsOnlyChangedFields() async throws {
        StubURLProtocol.route(host: host, ["PUT /api/v1/trackfile/editor": .json(Data("[]".utf8), status: 202)])
        try await client.updateTrackFiles([file(1), file(2)], FileEdit(releaseGroup: "X"))
        #expect(try body("PUT /api/v1/trackfile/editor") == .object(["trackFileIds": .array([.number(1), .number(2)]), "releaseGroup": .string("X")]))
    }

    @Test func noEditSendsNothing() async throws {
        StubURLProtocol.route(host: host, [:])
        try await client.updateTrackFiles([file(1)], FileEdit())
        try await client.updateTrackFiles([], FileEdit(releaseGroup: "X"))
        #expect(StubURLProtocol.requests(for: host).isEmpty)
    }

    /// The editor replaces the whole quality, so each file keeps its own Proper/Repack revision.
    @Test func qualityEditKeepsRevision() async throws {
        StubURLProtocol.route(host: host, ["PUT /api/v1/trackfile/editor": .json(Data("[]".utf8), status: 202)])
        let flac = QualityOption(id: 6, name: "FLAC", raw: .object(["id": .number(6), "name": .string("FLAC")]))
        try await client.updateTrackFiles([file(1), file(2, version: 2), file(3)], FileEdit(quality: flac))
        let bodies = try StubURLProtocol.requests(for: host).map { try JSONDecoder().decode(JSONValue.self, from: try #require($0.httpBody)) }
        #expect(bodies.count == 2)
        let proper = try #require(bodies.first { $0["trackFileIds"] == .array([.number(2)]) })
        #expect(proper["quality"]?["revision"]?["version"] == .number(2))
        #expect(proper["quality"]?["quality"]?["name"] == .string("FLAC"))
        let plain = try #require(bodies.first { $0["trackFileIds"] == .array([.number(1), .number(3)]) })
        #expect(plain["quality"]?["revision"]?["version"] == .number(1))
    }

    @Test func tracksByEdition() async throws {
        StubURLProtocol.route(host: host, ["GET /api/v1/track": .json(try load("track"))])
        let tracks = try await client.manualImporter().tracks(releaseID: 70)
        #expect(!tracks.isEmpty)
        #expect(query() == ["albumReleaseId": "70"])
    }

    @Test func deleteUsesTrackFilePaths() async throws {
        StubURLProtocol.route(host: host, [
            "DELETE /api/v1/trackfile/4": .json(Data("{}".utf8)),
            "DELETE /api/v1/trackfile/bulk": .json(Data("{}".utf8)),
        ])
        try await client.deleteTrackFiles(ids: [4])
        try await client.deleteTrackFiles(ids: [4, 5])
        #expect(try body("DELETE /api/v1/trackfile/bulk") == .object(["trackFileIds": .array([.number(4), .number(5)])]))
    }

    @Test func renameBody() async throws {
        StubURLProtocol.route(host: host, [
            "GET /api/v1/rename": .json(Data(#"[{"artistId":3,"albumId":7,"trackFileId":11,"existingPath":"a.flac","newPath":"b.flac"}]"#.utf8)),
            "POST /api/v1/command": .json(command),
        ])
        #expect(try await client.renamePreviews(artistID: 3).map(\.id) == [11])
        #expect(query() == ["artistId": "3"])
        #expect(try await client.renameFiles(artistID: 3, fileIDs: [11]) == 12)
        #expect(try body("POST /api/v1/command") == .object(["name": .string("RenameFiles"), "artistId": .number(3), "files": .array([.number(11)])]))
    }

    @Test func refreshAlbumBody() async throws {
        StubURLProtocol.route(host: host, ["POST /api/v1/command": .json(command)])
        _ = try await client.refreshAlbum(id: 7)
        #expect(try body("POST /api/v1/command") == .object(["name": .string("RefreshAlbum"), "albumId": .number(7)]))
    }

    @Test func releasesPath() async throws {
        StubURLProtocol.route(host: host, ["GET /api/v1/release": .json(Data(#"[{"guid":"g1","indexerId":2,"title":"Kesha - Rainbow FLAC","size":1,"approved":true,"rejections":["Not wanted"]}]"#.utf8))])
        let releases = try await client.releases(albumID: 7)
        #expect(releases.map(\.guid) == ["g1"])
        #expect(releases[0].languages.isEmpty)
        #expect(releases[0].rejections == ["Not wanted"])
        #expect(query() == ["albumId": "7"])
    }

    @Test func missingQuery() async throws {
        StubURLProtocol.route(host: host, ["GET /api/v1/wanted/missing": .json(try load("missing"))])
        let page = try await client.missing(page: 2, pageSize: 25)
        #expect(page.records.map(\.id) == [7, 8])
        #expect(page.records[0].artist?.artistName == "Kesha")
        #expect(query() == ["page": "2", "pageSize": "25", "sortKey": "releaseDate", "sortDirection": "descending",
                            "includeArtist": "true", "monitored": "true"])
    }

    @Test func searchAllBody() async throws {
        StubURLProtocol.route(host: host, ["POST /api/v1/command": .json(command)])
        #expect(try await client.searchAllMissing() == 12)
        #expect(try body("POST /api/v1/command") == .object(["name": .string("MissingAlbumSearch")]))
    }

    @Test func bulkEditBody() async throws {
        StubURLProtocol.route(host: host, ["PUT /api/v1/artist/editor": .json(Data("[]".utf8), status: 202)])
        try await client.bulkEdit(ids: [1, 2], ArtistBulkEdit(monitorNewItems: .new, metadataProfileID: 3, tags: [5], applyTags: .remove))
        #expect(try body("PUT /api/v1/artist/editor") == .object([
            "artistIds": .array([.number(1), .number(2)]), "monitorNewItems": .string("new"), "metadataProfileId": .number(3),
            "tags": .array([.number(5)]), "applyTags": .string("remove"),
        ]))
    }

    @Test func bulkDeleteBody() async throws {
        StubURLProtocol.route(host: host, ["DELETE /api/v1/artist/editor": .json(Data("{}".utf8))])
        try await client.bulkDelete(ids: [1], deleteFiles: true, addImportListExclusion: false)
        #expect(try body("DELETE /api/v1/artist/editor") == .object([
            "artistIds": .array([.number(1)]), "deleteFiles": .bool(true), "addImportListExclusion": .bool(false),
        ]))
    }

    @Test func importerUsesV1() async throws {
        StubURLProtocol.route(host: host, [
            "GET /api/v1/manualimport": .json(Data("[]".utf8)),
            "POST /api/v1/command": .json(command),
        ])
        let importer = client.manualImporter()
        #expect(importer.kind == .artist)
        _ = try await importer.files(.folder("/downloads"))
        #expect(try await importer.importAutomatically(folder: "/downloads") == 12)
        #expect(try body("POST /api/v1/command") == .object([
            "name": .string("DownloadedAlbumsScan"), "path": .string("/downloads"), "importMode": .string("copy"),
        ]))
    }

    @Test func noLanguagesForMusic() async throws {
        #expect(try await client.languages().isEmpty)
    }
}

@Suite struct Lidarr14bModelTests {
    func date(_ text: String) -> Date { try! Date(text, strategy: .iso8601) }

    @Test func missingOrder() {
        let albums = [
            Album(id: 3, title: "B", artistId: 1, releaseDate: date("2020-01-01T00:00:00Z")),
            Album(id: 1, title: "Undated", artistId: 1),
            Album(id: 2, title: "A", artistId: 1, releaseDate: date("2020-01-01T00:00:00Z")),
            Album(id: 4, title: "New", artistId: 1, releaseDate: date("2024-05-01T00:00:00Z")),
            Album(id: 5, title: "A", artistId: 1, releaseDate: date("2020-01-01T00:00:00Z")),
        ]
        #expect(albums.sorted(by: Album.missingOrder).map(\.id) == [4, 2, 5, 3, 1])
    }

    @Test func fileLabel() {
        let tracks = [
            Track(id: 1, albumId: 7, trackFileId: 11, absoluteTrackNumber: 3, mediumNumber: 1, title: "Hymn", hasFile: true),
            Track(id: 2, albumId: 7, trackFileId: 12, absoluteTrackNumber: 4, mediumNumber: 1, title: "Learn", hasFile: true),
            Track(id: 3, albumId: 7, trackFileId: 12, absoluteTrackNumber: 5, mediumNumber: 1, title: "Boots", hasFile: true),
        ]
        #expect(TrackFileText.label(fileID: 11, tracks: tracks) == "Track 3 · Hymn")
        #expect(TrackFileText.label(fileID: 12, tracks: tracks) == "Tracks 4–5")
        #expect(TrackFileText.label(fileID: 99, tracks: tracks) == nil)
    }

    @Test func missingTitle() {
        #expect(LidarrMissing.title(Album(id: 1, title: "Rainbow", artistId: 3, artist: Artist(id: 3, artistName: "Kesha"))) == "Kesha – Rainbow")
        #expect(LidarrMissing.title(Album(id: 1, title: "Rainbow", artistId: 3)) == "Rainbow")
    }

    @Test func releaseSearchTitle() {
        let search = AlbumReleaseSearch(client: FakeLidarr(), album: Album(id: 7, title: "Rainbow", artistId: 3), artistName: "Kesha")
        #expect(search.title == "Kesha – Rainbow")
        #expect(search.runtimeMinutes == nil)
        #expect(!search.showsLanguages)
        #expect(search.bitrateInKbps)
    }

    /// Lidarr sends no bitrate: it's estimated from the album's length, like the TV and movie lists.
    @Test func releaseBitrateFromAlbumLength() {
        let album = Album(id: 7, title: "Rainbow", artistId: 3, duration: 38 * 60_000 + 20_000)
        let search = AlbumReleaseSearch(client: FakeLidarr(), album: album)
        #expect(search.runtimeMinutes == 38)
        let release = Release(
            guid: "a", indexerId: 1, indexer: "i", title: "x", qualityName: "FLAC", size: 342_000_000,
            protocol: .torrent, approved: true, rejected: false
        )
        let kbps = (ReleaseList(releases: [release], runtimeMinutes: search.runtimeMinutes).bitrateMbps(release) ?? 0) * 1000
        #expect(kbps > 1190 && kbps < 1210)
    }

    @MainActor @Test func albumFilesLoad() async throws {
        let fake = FakeLidarr()
        let files = try JSONDecoder.server.decode([MediaFile].self, from: fixture("trackfile", in: .module))
        await fake.set(albums: [Album(id: 7, title: "Rainbow", artistId: 3)])
        await fake.set(tracks: [
            Track(id: 1, albumId: 7, trackFileId: 12, absoluteTrackNumber: 1, mediumNumber: 1, hasFile: true),
            Track(id: 2, albumId: 7, trackFileId: 11, absoluteTrackNumber: 2, mediumNumber: 1, hasFile: true),
        ])
        await fake.set(files: files)
        let model = AlbumDetailModel(albumID: 7, client: fake)
        await model.load()
        #expect(model.files.map(\.id) == [12, 11]) // track order
        #expect(model.fileLabel(files[0]) == "Track 2")
        #expect(await model.deleteFiles(ids: [12]))
        #expect(await fake.calls.contains("delete-files/12"))
        #expect(model.files.map(\.id) == [11])
    }

    @MainActor @Test func artistFilesGroupByAlbumNewestFirst() async throws {
        let fake = FakeLidarr()
        let files = try JSONDecoder.server.decode([MediaFile].self, from: fixture("trackfile", in: .module))
        await fake.set(files: files)
        await fake.set(albums: [
            Album(id: 6, title: "Warrior", artistId: 3, releaseDate: date("2012-01-01T00:00:00Z")),
            Album(id: 7, title: "Rainbow", artistId: 3, releaseDate: date("2017-01-01T00:00:00Z")),
        ])
        let model = ArtistFilesModel(artistID: 3, client: fake)
        await model.load()
        #expect(model.state.value?.map(\.title) == ["Rainbow"])
        #expect(model.allFiles.map(\.id) == [11, 12])
    }

    @MainActor @Test func bulkEditSplitsByServer() async {
        let main = FakeLidarr()
        let other = FakeLidarr()
        await main.set(artists: [Artist(id: 1, artistName: "Air"), Artist(id: 2, artistName: "Björk")])
        await other.set(artists: [Artist(id: 1, artistName: "Air")])
        let model = ArtistLibraryModel(servers: [ServerClient(tag: mainServer, client: main), ServerClient(tag: otherServer, client: other)])
        await model.load()
        model.selection.isSelecting = true
        model.selection.ids = [sid(1), sid(2), sid(1, on: otherServer)]
        #expect(model.selectedServers.count == 2)
        let outcome = await model.bulkEdit(ArtistBulkEdit(monitored: false))
        #expect(outcome?.failures.isEmpty == true)
        #expect(await main.calls.contains("bulk-edit/1,2"))
        #expect(await other.calls.contains("bulk-edit/1"))
        #expect(!model.selection.isSelecting)
    }
}
