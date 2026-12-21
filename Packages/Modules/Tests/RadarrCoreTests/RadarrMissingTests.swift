import Core
import Foundation
import LibraryManagerCore
import TestSupport
import Testing
@testable import RadarrCore

@Suite struct RadarrMissingTests {
    let host = uniqueHost()
    var client: RadarrClient {
        RadarrClient(http: HTTPClient(session: StubURLProtocol.session()), connection: Connection(baseURL: URL(string: "https://\(host)/")!, apiKey: "k"))
    }

    func page() async throws -> PagedRecords<Movie> {
        StubURLProtocol.route(host: host, ["GET /api/v3/wanted/missing": .json(try fixture("wanted-missing", in: .module))])
        return try await client.missing(page: 1, pageSize: 50)
    }

    @Test func missingQuery() async throws {
        StubURLProtocol.route(host: host, ["GET /api/v3/wanted/missing": .json(try fixture("wanted-missing", in: .module))])
        _ = try await client.missing(page: 3, pageSize: 50)
        let url = try #require(StubURLProtocol.requests(for: host).last?.url)
        #expect(Set(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []) == [
            URLQueryItem(name: "page", value: "3"), URLQueryItem(name: "pageSize", value: "50"),
            URLQueryItem(name: "sortKey", value: "movieMetadata.sortTitle"), URLQueryItem(name: "sortDirection", value: "ascending"),
            URLQueryItem(name: "monitored", value: "true"),
        ])
    }

    @Test func decodesMissingPage() async throws {
        let page = try await page()
        #expect(page.totalRecords == 3)
        #expect(page.records.map(\.isAvailable) == [true, false, false])
    }

    @Test func movieWithoutYearTitle() async throws {
        let movies = try await page().records
        #expect(MissingText.title(movies[0]) == "Dune: Part Two (2024)")
        #expect(MissingText.title(movies[2]) == "Untitled")
    }

    @Test func releasesListsOnlySetDates() async throws {
        let dune = try await page().records[0]
        let cinemas = try #require(dune.inCinemas).formatted(date: .abbreviated, time: .omitted)
        let digital = try #require(dune.digitalRelease).formatted(date: .abbreviated, time: .omitted)
        #expect(MissingText.releases(dune) == "In Cinemas \(cinemas) · Digital \(digital)")
    }

    @Test func noReleasesIsNil() async throws {
        #expect(MissingText.releases(try await page().records[1]) == nil)
    }

    @Test func searchAllMissingBody() async throws {
        StubURLProtocol.route(host: host, ["POST /api/v3/command": .json(Data(#"{"id": 42}"#.utf8))])
        let id = try await client.searchAllMissing()
        #expect(id == 42)
        let body = try JSONDecoder().decode(JSONValue.self, from: try #require(StubURLProtocol.lastBody(host: host, "POST /api/v3/command")))
        #expect(body == .object(["name": .string("MissingMoviesSearch"), "filterKey": .string("monitored"), "filterValue": .string("true")]))
    }
}

@Suite struct MovieMissingOrderTests {
    @Test func sortTitleAToZ() {
        let alien = Movie(id: 1, title: "Alien")
        let dune = Movie(id: 2, title: "The Dune", sortTitle: "dune")
        #expect(Movie.missingOrder(alien, dune))
        #expect(!Movie.missingOrder(dune, alien))
    }
}
