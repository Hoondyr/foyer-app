import Core
import Foundation
import Testing
import TestSupport
@testable import LibraryManagerCore

@Suite struct FileUpdateTests {
    let host = uniqueHost()
    let edit = FileEdit(releaseGroup: "NEW")

    var client: HTTPClient { HTTPClient(session: StubURLProtocol.session()) }
    var connection: Connection { Connection(baseURL: URL(string: "https://\(host)/")!, apiKey: "k") }

    func files(_ ids: [Int]) -> Data {
        Data(("[" + ids.map { #"{"id":\#($0),"releaseGroup":"OLD","sceneName":"keep"}"# }.joined(separator: ",") + "]").utf8)
    }

    func putBody(_ key: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: try #require(StubURLProtocol.lastBody(host: host, key)))
    }

    @Test func updateGetsByIdsThenPutsBulk() async throws {
        StubURLProtocol.route(host: host, [
            "GET /api/v3/episodefile": .json(files([4, 5])),
            "PUT /api/v3/episodefile/bulk": .json(Data("[]".utf8)),
        ])
        try await client.updateFiles(.episodeFile, ids: [4, 5], with: edit, on: connection)
        let get = try #require(StubURLProtocol.requests(for: host).first)
        #expect(get.url?.query == "episodeFileIds=4&episodeFileIds=5")
        let body = try putBody("PUT /api/v3/episodefile/bulk")
        #expect(body[0]?["id"] == .number(4))
        #expect(body[1]?["releaseGroup"] == .string("NEW"))
        #expect(body[1]?["sceneName"] == .string("keep"))
    }

    @Test func movieFilesUseMovieFileIds() async throws {
        StubURLProtocol.route(host: host, [
            "GET /api/v3/moviefile": .json(files([9])),
            "PUT /api/v3/moviefile/bulk": .json(Data("[]".utf8)),
        ])
        try await client.updateFiles(.movieFile, ids: [9], with: edit, on: connection)
        #expect(StubURLProtocol.requests(for: host).first?.url?.query == "movieFileIds=9")
        #expect(try putBody("PUT /api/v3/moviefile/bulk")[0]?["releaseGroup"] == .string("NEW"))
    }

    @Test func updateSendsOnlyFilesTheServerReturned() async throws {
        StubURLProtocol.route(host: host, [
            "GET /api/v3/episodefile": .json(files([4])),
            "PUT /api/v3/episodefile/bulk": .json(Data("[]".utf8)),
        ])
        try await client.updateFiles(.episodeFile, ids: [4, 5], with: edit, on: connection)
        let body = try putBody("PUT /api/v3/episodefile/bulk")
        guard case let .array(items) = body else { Issue.record("not an array"); return }
        #expect(items.map { $0["id"] } == [.number(4)])
    }

    @Test func emptyEditOrNoIdsSendsNothing() async throws {
        StubURLProtocol.route(host: host, [:])
        try await client.updateFiles(.episodeFile, ids: [], with: edit, on: connection)
        try await client.updateFiles(.episodeFile, ids: [4], with: FileEdit(), on: connection)
        #expect(StubURLProtocol.requests(for: host).isEmpty)
    }

    @Test func putFailureSurfaces() async throws {
        StubURLProtocol.route(host: host, [
            "GET /api/v3/episodefile": .json(files([4])),
            "PUT /api/v3/episodefile/bulk": .json(Data(#"{"message":"boom"}"#.utf8), status: 500),
        ])
        await #expect(throws: APIError.self) { try await client.updateFiles(.episodeFile, ids: [4], with: edit, on: connection) }
    }
}
