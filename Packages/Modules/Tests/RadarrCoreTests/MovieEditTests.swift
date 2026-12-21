import Core
import Foundation
import LibraryManagerCore
import TestSupport
import Testing
@testable import RadarrCore

@Suite struct MovieEditTests {
    func movie(_ json: String) throws -> Movie { try JSONDecoder.server.decode(Movie.self, from: Data(json.utf8)) }
    func raw(_ json: String) throws -> JSONValue { try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8)) }

    let full = #"{"id":7,"title":"Dune","monitored":true,"qualityProfileId":2,"minimumAvailability":"announced","path":"/movies/Dune","tags":[4],"titleSlug":"dune","collection":{"title":"x"}}"#

    @Test func decodesEditFields() throws {
        let m = try JSONDecoder.server.decode(Movie.self, from: fixture("movie-7", in: .module))
        #expect(m.path == "/movies/Dune Part Two (2024)")
        #expect(m.minimumAvailability == .released)
        #expect(m.tags == [1])
        #expect(m.titleSlug == "dune-part-two-2024")
    }

    @Test func unknownAvailabilityIsNil() throws {
        #expect(try movie(#"{"id":1,"title":"x","minimumAvailability":"tba"}"#).minimumAvailability == nil)
    }

    @Test func untouchedDraftIsEmpty() throws {
        let draft = MovieEditDraft(movie: try movie(full))
        #expect(draft.isEmpty)
        #expect(draft.apply(to: try raw(full)) == (try raw(full)))
    }

    @Test func untouchedUnknownAvailabilityIsNotWritten() throws {
        let json = #"{"id":1,"title":"x","minimumAvailability":"tba"}"#
        let draft = MovieEditDraft(movie: try movie(json))
        #expect(draft.isEmpty)
        #expect(draft.apply(to: try raw(json))["minimumAvailability"] == .string("tba"))
    }

    @Test func applyWritesOnlyChangedKeys() throws {
        var draft = MovieEditDraft(movie: try movie(full))
        draft.minimumAvailability = .released
        var result = draft.apply(to: try raw(full))
        #expect(result["minimumAvailability"] == .string("released"))
        result["minimumAvailability"] = .string("announced")
        #expect(result == (try raw(full)))
    }

    @Test func untouchedPathSendsNoMove() throws {
        var draft = MovieEditDraft(movie: try movie(full))
        draft.tagIDs = [4, 2]
        #expect(!draft.pathChanged)
        #expect(draft.apply(to: try raw(full))["tags"] == .array([.number(2), .number(4)]))
        draft.path = "/movies2/Dune"
        #expect(draft.pathChanged)
    }

    @Test func updateSendsMoveFilesQuery() async throws {
        let host = uniqueHost()
        let client = RadarrClient(http: HTTPClient(session: StubURLProtocol.session()), connection: Connection(baseURL: URL(string: "https://\(host)/")!, apiKey: "k"))
        StubURLProtocol.route(host: host, [
            "GET /api/v3/movie/7": .json(Data(full.utf8)),
            "PUT /api/v3/movie/7": .json(Data("{}".utf8), status: 202),
        ])
        var draft = MovieEditDraft(movie: try movie(full))
        draft.path = "/movies2/Dune"
        try await client.updateMovie(id: 7, draft, moveFiles: false)
        #expect(StubURLProtocol.requests(for: host).last?.url?.query == "moveFiles=false")
        let body = try JSONDecoder().decode(JSONValue.self, from: try #require(StubURLProtocol.lastBody(host: host, "PUT /api/v3/movie/7")))
        #expect(body["path"] == .string("/movies2/Dune"))
        #expect(body["collection"] != nil)
    }
}

@MainActor
@Suite struct MovieSaveTests {
    let fake = FakeRadarr()

    @Test func saveReloadsMovie() async throws {
        await fake.set(movies: [Movie(id: 7, title: "Dune")])
        let model = MovieDetailModel(movieID: 7, client: fake)
        await model.load()
        var draft = MovieEditDraft(movie: try #require(model.movie.value))
        draft.monitored.toggle()
        #expect(await model.save(draft, moveFiles: true))
        let calls = await fake.calls
        let index = try #require(calls.firstIndex(of: "update-movie/7/true"))
        #expect(calls[index...].contains("movie/7"))
    }

    @Test func saveFailureReported() async throws {
        await fake.set(movies: [Movie(id: 7, title: "Dune")])
        let model = MovieDetailModel(movieID: 7, client: fake)
        await model.load()
        var draft = MovieEditDraft(movie: try #require(model.movie.value))
        draft.monitored.toggle()
        await fake.set(failure: .notFound)
        #expect(!(await model.save(draft, moveFiles: false)))
        #expect(model.lastActionError == .notFound)
    }
}
