import Core
import Foundation
import Testing
import TestSupport
@testable import LibraryManagerCore

@Suite struct ImportFolderTests {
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

    func queryItems() -> Set<URLQueryItem> {
        let url = StubURLProtocol.requests(for: host).last?.url
        return Set(url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? [])
    }

    @Test func downloadQueryUnchanged() async throws {
        StubURLProtocol.route(host: host, ["GET /api/v3/manualimport": .json(Data("[]".utf8))])
        _ = try await importer().files(.download("QB123"))
        #expect(queryItems() == [URLQueryItem(name: "downloadId", value: "QB123"), URLQueryItem(name: "filterExistingFiles", value: "false")])
    }

    @Test func folderQueryKeepsPathAsTyped() async throws {
        StubURLProtocol.route(host: host, ["GET /api/v3/manualimport": .json(Data("[]".utf8))])
        for path in [#"D:\Downloads\Show"#, "/data/dl/"] {
            _ = try await importer().files(.folder(path))
            #expect(queryItems() == [URLQueryItem(name: "folder", value: path), URLQueryItem(name: "filterExistingFiles", value: "true")])
        }
    }

    @Test func fileSystemQuery() async throws {
        StubURLProtocol.route(host: host, ["GET /api/v3/filesystem": .json(Data(#"{"directories": [], "files": []}"#.utf8))])
        _ = try await importer().folders(in: "/data/")
        #expect(queryItems() == [
            URLQueryItem(name: "path", value: "/data/"), URLQueryItem(name: "includeFiles", value: "false"),
            URLQueryItem(name: "allowFoldersWithoutTrailingSlashes", value: "true"),
        ])
    }

    @Test func decodesFolderListing() async throws {
        let json = #"{"parent": "/data/", "directories": [{"type": "folder", "name": "downloads", "path": "/data/downloads/", "size": 0}], "files": []}"#
        StubURLProtocol.route(host: host, ["GET /api/v3/filesystem": .json(Data(json.utf8))])
        let listing = try await importer().folders(in: "/data/downloads")
        #expect(listing.parent == "/data/")
        #expect(listing.folders == [ServerFolder(name: "downloads", path: "/data/downloads/")])
    }

    @Test func decodesRootListingWithoutParent() async throws {
        let json = #"{"directories": [{"type": "drive", "name": "D:\\", "path": "D:\\"}]}"#
        StubURLProtocol.route(host: host, ["GET /api/v3/filesystem": .json(Data(json.utf8))])
        let listing = try await importer().folders(in: "")
        #expect(listing.parent == nil)
        #expect(listing.folders.map(\.path) == [#"D:\"#])
    }

    @Test func importAutomaticallyBody() async throws {
        StubURLProtocol.route(host: host, ["POST /api/v3/command": .json(Data(#"{"id": 77}"#.utf8))])
        for (kind, name) in [(ImportKind.series, "DownloadedEpisodesScan"), (.movie, "DownloadedMoviesScan")] {
            let id = try await importer(kind).importAutomatically(folder: "/data/dl/x")
            #expect(id == 77)
            let body = try JSONDecoder().decode(JSONValue.self, from: try #require(StubURLProtocol.lastBody(host: host, "POST /api/v3/command")))
            #expect(body == .object(["name": .string(name), "path": .string("/data/dl/x"), "importMode": .string("copy")]))
        }
    }

    let start = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func recentMovesToTopAndKeepsTen() {
        var folders = ImportFolders()
        for index in 0..<12 { folders.used("/f/\(index)", at: start.addingTimeInterval(Double(index))) }
        folders.used("/f/5", at: start.addingTimeInterval(100))
        #expect(folders.recent.count == 10)
        #expect(folders.recent.first?.path == "/f/5")
        #expect(folders.recent.first?.lastUsed == start.addingTimeInterval(100))
        #expect(folders.recent.map(\.path) == ["/f/5", "/f/11", "/f/10", "/f/9", "/f/8", "/f/7", "/f/6", "/f/4", "/f/3", "/f/2"])
    }

    @Test func recentTreatsTrailingSlashAsSame() {
        var folders = ImportFolders()
        folders.used("/data/x", at: start)
        folders.used("/data/x/", at: start.addingTimeInterval(1))
        folders.used(#"D:\dl"#, at: start.addingTimeInterval(2))
        folders.used(#"D:\dl\"#, at: start.addingTimeInterval(3))
        #expect(folders.recent.map(\.path) == [#"D:\dl\"#, "/data/x/"])
    }

    @Test func isRecentTreatsTrailingSlashAsSame() {
        var folders = ImportFolders()
        folders.used("/data/x", at: start)
        #expect(folders.isRecent("/data/x/"))
        #expect(folders.isRecent("/data/x"))
        #expect(!folders.isRecent("/data/y"))
    }

    @Test func removeRecent() {
        var folders = ImportFolders()
        folders.used("/a", at: start)
        folders.used("/b", at: start)
        folders.removeRecent("/a/")
        #expect(folders.recent.map(\.path) == ["/b"])
    }

    @Test func toggleFavorite() {
        var folders = ImportFolders()
        folders.toggleFavorite("/a")
        #expect(folders.isFavorite("/a/"))
        #expect(folders.favorites == ["/a"])
        folders.toggleFavorite("/a/")
        #expect(!folders.isFavorite("/a"))
        #expect(folders.favorites.isEmpty)
    }

    @Test func roundTripsAsJSON() throws {
        var folders = ImportFolders()
        folders.used("/a", at: start)
        folders.toggleFavorite("/b")
        let data = try JSONEncoder().encode(folders)
        #expect(try JSONDecoder().decode(ImportFolders.self, from: data) == folders)
    }
}
