import Core
import Foundation
import LibraryManagerCore
import TestSupport
import Testing
@testable import RadarrCore

@Suite struct RadarrClientTests {
    let host = uniqueHost()
    var client: RadarrClient {
        RadarrClient(
            http: HTTPClient(session: StubURLProtocol.session()),
            connection: Connection(baseURL: URL(string: "https://\(host)/radarr/")!, apiKey: "k")
        )
    }

    func load(_ name: String) throws -> Data { try fixture(name, in: .module) }

    func body(_ key: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: try #require(StubURLProtocol.lastBody(host: host, key)))
    }

    @Test func decodesMoviesFixture() async throws {
        StubURLProtocol.route(host: host, ["GET /radarr/api/v3/movie": .json(try load("movie"))])
        let movies = try await client.movies()
        #expect(movies.count == 2)
        let dune = movies[0]
        #expect(dune.movieFile?.qualityName == "Bluray-1080p")
        #expect(dune.sizeOnDisk == 9_019_431_321)
        #expect(dune.digitalRelease != nil)
        #expect(movies[1].status == .announced)
        #expect(movies[1].images.isEmpty)
        #expect(movies[1].movieFile == nil)
    }

    @Test func updateMonitoredPreservesUnknownFields() async throws {
        StubURLProtocol.route(host: host, [
            "GET /radarr/api/v3/movie/7": .json(try load("movie-7")),
            "PUT /radarr/api/v3/movie/7": .json(try load("movie-7")),
        ])
        try await client.setMovieMonitored(id: 7, false)
        let sent = try body("PUT /radarr/api/v3/movie/7")
        #expect(sent["monitored"] == .bool(false))
        #expect(sent["tags"] == .array([.number(1)]))
        #expect(sent["minimumAvailability"] == .string("released"))
        #expect(sent["path"] == .string("/movies/Dune Part Two (2024)"))
    }

    @Test func addSendsLookupPlusOptions() async throws {
        StubURLProtocol.route(host: host, [
            "GET /radarr/api/v3/movie/lookup": .json(try load("lookup")),
            "POST /radarr/api/v3/movie": .json(try load("movie-7"), status: 201),
        ])
        let arrival = try #require(try await client.lookup(term: "arrival").first { $0.tmdbId == 329_865 })
        _ = try await client.add(arrival, qualityProfileID: 4, rootFolderPath: "/movies/", minimumAvailability: .released, searchNow: true)
        let sent = try body("POST /radarr/api/v3/movie")
        #expect(sent["tmdbId"] == .number(329_865))
        #expect(sent["titleSlug"] == .string("arrival-329865"))
        #expect(sent["qualityProfileId"] == .number(4))
        #expect(sent["rootFolderPath"] == .string("/movies/"))
        #expect(sent["monitored"] == .bool(true))
        #expect(sent["minimumAvailability"] == .string("released"))
        #expect(sent["addOptions"]?["searchForMovie"] == .bool(true))
    }

    @Test func lookupMarksExistingMovie() async throws {
        StubURLProtocol.route(host: host, ["GET /radarr/api/v3/movie/lookup": .json(try load("lookup"))])
        #expect(try await client.lookup(term: "x").map(\.existingID) == [7, nil])
    }

    @Test func searchMoviePostsCommand() async throws {
        StubURLProtocol.route(host: host, ["POST /radarr/api/v3/command": .json(Data("{}".utf8), status: 201)])
        try await client.searchMovie(id: 7)
        #expect(try body("POST /radarr/api/v3/command") == .object(["name": .string("MoviesSearch"), "movieIds": .array([.number(7)])]))
    }

    @Test func calendarAndQueueDecode() async throws {
        StubURLProtocol.route(host: host, [
            "GET /radarr/api/v3/calendar": .json(try load("calendar")),
            "GET /radarr/api/v3/queue": .json(try load("queue")),
        ])
        let start = try Date("2026-12-08T00:00:00Z", strategy: .iso8601)
        #expect(try await client.calendar(start: start, end: start.addingTimeInterval(30 * 86_400)).first?.title == "Soon")
        let queue = try await client.queue()
        #expect(queue.first?.movie?.title == "Soon")
        let url = try #require(StubURLProtocol.requests(for: host).last?.url)
        #expect(url.query?.contains("includeMovie=true") == true)
    }

    @Test func deleteMoviePassesDeleteFiles() async throws {
        StubURLProtocol.route(host: host, ["DELETE /radarr/api/v3/movie/7": .json(Data())])
        try await client.deleteMovie(id: 7, deleteFiles: false)
        #expect(StubURLProtocol.requests(for: host).last?.url?.query == "deleteFiles=false")
    }

    @Test func manualImporterUsesLibrary() async throws {
        StubURLProtocol.route(host: host, ["GET /radarr/api/v3/movie": .json(try load("movie"))])
        let importer = client.manualImporter()
        #expect(importer.kind == .movie)
        let choices = try await importer.mediaChoices()
        #expect(choices.map(\.title) == ["Dune: Part Two", "Future Film"])
        #expect(choices.first?.id == 7)
        #expect(choices.first?.year == 2024)
        #expect(try await importer.episodes(seriesID: 7).isEmpty)
    }

    /// The web UI shows downloads the server couldn't match to a movie; the API hides them unless asked.
    @Test func queueIncludesUnmatchedDownloads() async throws {
        StubURLProtocol.route(host: host, ["GET /radarr/api/v3/queue": .json(try load("queue"))])
        _ = try await client.queue()
        let query = try #require(StubURLProtocol.requests(for: host).last?.url?.query)
        #expect(query.contains("includeUnknownMovieItems=true"))
    }

    @Test func movieFilesAndExtrasDecode() async throws {
        StubURLProtocol.route(host: host, [
            "GET /radarr/api/v3/moviefile": .json(try load("moviefile")),
            "GET /radarr/api/v3/extrafile": .json(try load("extrafile")),
        ])
        let files = try await client.movieFiles(movieID: 7)
        #expect(files.first?.customFormatScore == 1500)
        #expect(files.first?.mediaInfo?.audioChannels == 7.1)
        #expect(StubURLProtocol.requests(for: host).last?.url?.query == "movieId=7")
        let extras = try await client.extraFiles(movieID: 7)
        #expect(extras.map(\.relativePath) == ["Dune Part Two (2024).en.srt", "movie.nfo"])
        #expect(extras.first?.type == "subtitle")
        #expect(StubURLProtocol.requests(for: host).last?.url?.query == "movieId=7")
    }

    @Test func deleteOneMovieFile() async throws {
        StubURLProtocol.route(host: host, ["DELETE /radarr/api/v3/moviefile/70": .json(Data())])
        try await client.deleteMovieFiles(ids: [70])
        let request = try #require(StubURLProtocol.requests(for: host).last)
        #expect(request.httpMethod == "DELETE")
        #expect(request.url?.path == "/radarr/api/v3/moviefile/70")
    }

    @Test func deleteSeveralMovieFiles() async throws {
        StubURLProtocol.route(host: host, ["DELETE /radarr/api/v3/moviefile/bulk": .json(Data())])
        try await client.deleteMovieFiles(ids: [70, 71])
        #expect(try body("DELETE /radarr/api/v3/moviefile/bulk") == .object(["movieFileIds": .array([.number(70), .number(71)])]))
    }

    @Test func renamePreviewQueriesMovie() async throws {
        StubURLProtocol.route(host: host, ["GET /radarr/api/v3/rename": .json(Data(#"[{"movieFileId":9,"existingPath":"a","newPath":"b"}]"#.utf8))])
        let previews = try await client.renamePreview(movieID: 7)
        #expect(previews.map(\.id) == [9])
        #expect(StubURLProtocol.requests(for: host).last?.url?.query == "movieId=7")
    }

    @Test func renameSendsCommandWithFiles() async throws {
        StubURLProtocol.route(host: host, ["POST /radarr/api/v3/command": .json(Data(#"{"id":41}"#.utf8), status: 201)])
        let id = try await client.renameFiles(movieID: 7, fileIDs: [9])
        #expect(id == 41)
        #expect(try body("POST /radarr/api/v3/command") == .object([
            "name": .string("RenameFiles"), "movieId": .number(7), "files": .array([.number(9)]),
        ]))
    }

    @Test func renameWithNoneSelectedSendsNothing() async throws {
        StubURLProtocol.route(host: host, [:])
        #expect(try await client.renameFiles(movieID: 7, fileIDs: []) == nil)
        #expect(StubURLProtocol.requests(for: host).isEmpty)
    }

    @Test func refreshSendsCommand() async throws {
        StubURLProtocol.route(host: host, ["POST /radarr/api/v3/command": .json(Data(#"{"id":42}"#.utf8), status: 201)])
        #expect(try await client.refreshMovie(id: 7) == 42)
        #expect(try body("POST /radarr/api/v3/command") == .object(["name": .string("RefreshMovie"), "movieIds": .array([.number(7)])]))
    }

    /// The movie screen asks for its own downloads only; the answer is a bare list.
    @Test func queueDetailsForOneMovie() async throws {
        let json = #"[{"id": 7, "movieId": 3, "status": "queued", "size": 100, "sizeleft": 100, "statusMessages": []}]"#
        StubURLProtocol.route(host: host, ["GET /radarr/api/v3/queue/details": .json(Data(json.utf8))])
        let records = try await client.queueDetails(movieID: 3)
        #expect(records.map(\.movieId) == [3])
        #expect(StubURLProtocol.requests(for: host).last?.url?.query == "movieId=3")
    }
}
