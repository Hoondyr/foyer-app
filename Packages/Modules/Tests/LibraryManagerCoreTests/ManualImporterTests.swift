import Core
import Foundation
import Testing
import TestSupport
@testable import LibraryManagerCore

@Suite struct ManualImporterTests {
    let host = uniqueHost()

    func importer(_ kind: ImportKind = .series) -> ManagerManualImporter {
        ManagerManualImporter(
            kind: kind,
            http: HTTPClient(session: StubURLProtocol.session()),
            connection: Connection(baseURL: URL(string: "https://\(host)/")!, apiKey: "k"),
            mediaChoices: { () async throws(APIError) -> [ImportMediaChoice] in [] },
            episodes: { (_: Int) async throws(APIError) -> [ImportEpisode] in [] }
        )
    }

    func body(_ key: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: try #require(StubURLProtocol.lastBody(host: host, key)))
    }

    @Test func listsFilesForDownload() async throws {
        StubURLProtocol.route(host: host, ["GET /api/v3/manualimport": .json(try fixture("manualimport-sonarr", in: .module))])
        let files = try await importer().files(.download("QB123"))
        #expect(files.count == 2)
        let query = try #require(StubURLProtocol.requests(for: host).last?.url?.query)
        #expect(query.contains("downloadId=QB123"))
        #expect(query.contains("filterExistingFiles=false"))
    }

    @Test func listFailureSurfaces() async throws {
        StubURLProtocol.route(host: host, ["GET /api/v3/manualimport": .json(Data(#"{"message":"boom"}"#.utf8), status: 500)])
        await #expect(throws: APIError.self) { try await importer().files(.download("QB123")) }
    }

    @Test func reprocessPostsItems() async throws {
        StubURLProtocol.route(host: host, ["POST /api/v3/manualimport": .json(try fixture("manualimport-reprocess-sonarr", in: .module))])
        let files = try importFiles("manualimport-sonarr")
        let reply = try await importer().reprocess([files[1]])
        #expect(reply.map(\.episodes.first?.id) == [107])
        #expect(try body("POST /api/v3/manualimport") == .array([files[1].reprocessItem(.series)]))
    }

    @Test func reprocessOfNothingSkipsTheServer() async throws {
        StubURLProtocol.route(host: host, [:])
        let reply = try await importer().reprocess([])
        #expect(reply.isEmpty)
        #expect(StubURLProtocol.requests(for: host).isEmpty)
    }

    @Test func importPostsCommand() async throws {
        StubURLProtocol.route(host: host, ["POST /api/v3/command": .json(Data(#"{"id": 55, "name": "ManualImport"}"#.utf8))])
        let file = try importFiles("manualimport-radarr")[0]
        let id = try await importer(.movie).startImport([file], mode: .copy)
        #expect(id == 55)
        #expect(try body("POST /api/v3/command") == .object([
            "name": .string("ManualImport"),
            "importMode": .string("copy"),
            "files": .array([file.importItem(.movie)]),
        ]))
    }

    @Test func automaticImportHardlinksOrCopies() async throws {
        StubURLProtocol.route(host: host, ["POST /api/v3/command": .json(Data(#"{"id": 56, "name": "DownloadedMoviesScan"}"#.utf8))])
        let id = try await importer(.movie).importAutomatically(folder: "/data/downloads/x")
        #expect(id == 56)
        #expect(try body("POST /api/v3/command") == .object([
            "name": .string("DownloadedMoviesScan"),
            "path": .string("/data/downloads/x"),
            "importMode": .string("copy"),
        ]))
    }

    @Test func qualitiesAndLanguages() async throws {
        StubURLProtocol.route(host: host, [
            "GET /api/v3/qualitydefinition": .json(try fixture("qualitydefinition", in: .module)),
            "GET /api/v3/language": .json(try fixture("language", in: .module)),
        ])
        let importer = importer()
        #expect(try await importer.qualities().map(\.name) == ["Unknown", "WEBDL-1080p", "Bluray-1080p"])
        #expect(try await importer.languages().map(\.name) == ["Unknown", "English", "French"])
    }

    @Test func commandStatus() async throws {
        StubURLProtocol.route(host: host, ["GET /api/v3/command/55": .json(Data(#"{"id": 55, "status": "completed", "message": "Completed"}"#.utf8))])
        let status = try await importer().commandStatus(id: 55)
        #expect(status.state == .completed)
    }
}
