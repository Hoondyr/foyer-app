import Core
import Foundation
import Testing
import TestSupport
@testable import LibraryManagerCore

/// Music files map to an artist, an album (by id) and its tracks.
@Suite struct ManualImportLidarrTests {
    func files() throws -> [ManualImportFile] { try importFiles("manualimport-lidarr") }

    @Test func decodesLidarrFile() throws {
        let files = try files()
        let main = files[0]
        #expect(main.relativePath == "01 - Bastards.flac")
        #expect(main.mediaID == 3)
        #expect(main.mediaTitle == "Kesha")
        #expect(main.albumID == 7)
        #expect(main.albumTitle == "Rainbow")
        #expect(main.albumReleaseID == 70)
        #expect(main.episodes == [ImportEpisode(id: 101, seasonNumber: 1, episodeNumber: 1, title: "Bastards", hasFile: false)])
        #expect(main.qualityName == "FLAC")
        #expect(main.releaseGroup == "GRP")
        #expect(main.downloadID == "SAB9")
        #expect(files[1].albumID == nil)
        #expect(files[1].albumReleaseID == nil) // 0 means none
        #expect(files[1].rejections == ["Couldn't find similar album"])
        #expect(files[2].mediaID == nil)
    }

    @Test func matchLines() throws {
        let files = try files()
        #expect(files[2].matchLine(.artist) == "No artist chosen")
        #expect(files[1].matchLine(.artist) == "Kesha · No album")
        var noTracks = files[0]
        noTracks.episodes = []
        #expect(noTracks.matchLine(.artist) == "Kesha · Rainbow · No tracks")
        var several = files[0]
        several.episodes = [1, 2, 3, 5].map { ImportEpisode(id: $0, seasonNumber: 1, episodeNumber: $0, title: nil, hasFile: false) }
        #expect(several.matchLine(.artist) == "Kesha · Rainbow · Tracks 1–3, 5")
        #expect(files[0].matchLine(.artist) == "Kesha · Rainbow · Track 1")
    }

    @Test func reprocessSendsNullRelease() throws {
        let item = try files()[1].reprocessItem(.artist)
        #expect(item["artistId"] == .number(3))
        #expect(item["albumId"] == .null)
        #expect(item["albumReleaseId"] == .null)
        #expect(item["trackIds"] == .array([]))
        #expect(keys(item) == ["path", "artistId", "albumId", "albumReleaseId", "trackIds", "quality", "releaseGroup",
                               "indexerFlags", "downloadId", "disableReleaseSwitching"])
    }

    @Test func importBody() throws {
        let item = try files()[0].importItem(.artist)
        #expect(keys(item) == ["path", "artistId", "albumId", "albumReleaseId", "trackIds", "quality", "releaseGroup",
                               "indexerFlags", "downloadId", "disableReleaseSwitching"])
        #expect(item["albumId"] == .number(7))
        #expect(item["albumReleaseId"] == .number(70))
        #expect(item["trackIds"] == .array([.number(101)]))
        #expect(item["disableReleaseSwitching"] == .bool(false))
    }

    @Test func albumEditClearsTracks() throws {
        var model = ManualImportModel(kind: .artist, files: try files())
        let path = try files()[0].path
        model.apply(.album(id: 8, title: "Warrior"), to: [path])
        let file = try #require(model.files.first { $0.path == path })
        #expect(file.albumID == 8)
        #expect(file.albumTitle == "Warrior")
        #expect(file.albumReleaseID == nil)
        #expect(file.episodes.isEmpty)
        model.apply(.media(id: 4, title: "Other", year: nil), to: [path])
        let moved = try #require(model.files.first { $0.path == path })
        #expect(moved.albumID == nil)
        #expect(moved.albumTitle == nil)
    }

    @Test func blockedWithoutRelease() throws {
        var model = ManualImportModel(kind: .artist, files: try files())
        model.selectNone()
        model.toggle(try files()[0].path)
        #expect(model.canImport)
        var noRelease = try files()[0]
        noRelease.albumReleaseID = nil
        var second = ManualImportModel(kind: .artist, files: [noRelease])
        second.selectAll()
        #expect(!second.canImport)
        #expect(second.blockReason == "Waiting for Lidarr to match 1 file")
    }

    @Test func recheckFillsAlbumReleaseAndTracks() throws {
        let original = try files()
        var model = ManualImportModel(kind: .artist, files: original)
        model.apply(.album(id: 7, title: "Rainbow"), to: [original[1].path])
        var reply = original[0]
        reply = ManualImportFileCopy.with(path: original[1].path, from: reply)
        model.merge(rechecked: [reply])
        let file = try #require(model.files.first { $0.path == original[1].path })
        #expect(file.albumReleaseID == 70)
        #expect(file.episodes.map(\.id) == [101])
        #expect(model.selection.contains(file.id))
    }

    /// Tracks picked before the server chose an edition may belong to another edition, so the
    /// edition's own matched tracks replace them when it arrives.
    @Test func recheckReplacesTracksWhenEditionArrives() throws {
        let original = try files()
        var model = ManualImportModel(kind: .artist, files: original)
        let path = original[1].path
        model.apply(.album(id: 7, title: "Rainbow"), to: [path])
        model.apply(.episodes([ImportEpisode(id: 999, seasonNumber: 1, episodeNumber: 1, title: nil, hasFile: false)]), to: [path])
        model.merge(rechecked: [ManualImportFileCopy.with(path: path, from: original[0])])
        let file = try #require(model.files.first { $0.path == path })
        #expect(file.albumReleaseID == 70)
        #expect(file.episodes.map(\.id) == [101])
    }

    @Test func seriesBodyUnchanged() throws {
        let file = try importFiles("manualimport-sonarr")[0]
        #expect(keys(file.reprocessItem(.series)) == ["path", "seriesId", "languages", "releaseGroup", "indexerFlags", "quality",
                                                      "episodeIds", "downloadId", "seasonNumber", "releaseType"])
        #expect(keys(file.importItem(.series)) == ["path", "seriesId", "languages", "releaseGroup", "indexerFlags", "quality",
                                                   "episodeIds", "folderName", "downloadId", "releaseType"])
    }

    @Test func scanCommandForArtist() {
        #expect(ImportKind.artist.scanCommand == "DownloadedAlbumsScan")
        #expect(ImportKind.artist.mediaKey == "artistId")
    }

    @Test func importerUsesVersionAndHasNoLanguages() async throws {
        let host = uniqueHost()
        StubURLProtocol.route(host: host, ["GET /api/v1/manualimport": .json(try fixture("manualimport-lidarr", in: .module))])
        let importer = ManagerManualImporter(
            kind: .artist, http: HTTPClient(session: StubURLProtocol.session()),
            connection: Connection(baseURL: URL(string: "https://\(host)/")!, apiKey: "k"), version: .v1,
            mediaChoices: { () async throws(APIError) -> [ImportMediaChoice] in [] },
            episodes: { (_: Int) async throws(APIError) -> [ImportEpisode] in [] }
        )
        #expect(try await importer.files(.download("SAB9")).count == 3)
        #expect(try await importer.languages().isEmpty)
        #expect(try await importer.albums(artistID: 3).isEmpty)
    }
}

/// A server reply for another path, built through JSON so it stays a faithful decode.
enum ManualImportFileCopy {
    static func with(path: String, from file: ManualImportFile) -> ManualImportFile {
        let json: JSONValue = .object([
            "path": .string(path), "size": .number(1),
            "artist": .object(["id": .number(Double(file.mediaID ?? 0)), "artistName": .string(file.mediaTitle ?? "")]),
            "album": .object(["id": .number(Double(file.albumID ?? 0)), "title": .string(file.albumTitle ?? "")]),
            "albumReleaseId": .number(Double(file.albumReleaseID ?? 0)),
            "tracks": .array(file.episodes.map { .object(["id": .number(Double($0.id)), "mediumNumber": .number(1), "absoluteTrackNumber": .number(Double($0.episodeNumber))]) }),
            "rejections": .array([]),
        ])
        return try! JSONDecoder.server.decode(ManualImportFile.self, from: JSONEncoder().encode(json))
    }
}
