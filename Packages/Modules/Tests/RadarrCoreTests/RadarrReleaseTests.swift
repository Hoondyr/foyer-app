import Core
import Foundation
import LibraryManagerCore
import TestSupport
import Testing
@testable import RadarrCore

@Suite struct RadarrReleaseTests {
    let host = uniqueHost()
    var client: RadarrClient {
        RadarrClient(http: HTTPClient(session: StubURLProtocol.session()),
                     connection: Connection(baseURL: URL(string: "https://\(host)/")!, apiKey: "k"))
    }

    @Test func movieReleasesQuery() async throws {
        StubURLProtocol.route(host: host, ["GET /api/v3/release": .json(Data("[]".utf8))])
        _ = try await client.releases(movieID: 9)
        #expect(StubURLProtocol.requests(for: host).last?.url?.query == "movieId=9")
    }

    @Test func searchReturnsCommandID() async throws {
        StubURLProtocol.route(host: host, ["POST /api/v3/command": .json(Data(#"{"id":12}"#.utf8), status: 201)])
        #expect(try await client.searchMovie(id: 9) == 12)
    }

    @Test func commandStatusPath() async throws {
        StubURLProtocol.route(host: host, ["GET /api/v3/command/12": .json(Data(#"{"id":12,"status":"failed","message":"No indexers"}"#.utf8))])
        let status = try await client.commandStatus(id: 12)
        #expect(status.state == .failed)
        #expect(status.message == "No indexers")
    }

    @Test func movieSearchUsesTitleAndRuntime() {
        let search = MovieReleaseSearch(client: client, movie: Movie(id: 9, title: "Shrek", runtime: 90))
        #expect(search.title == "Shrek")
        #expect(search.runtimeMinutes == 90)
    }
}
