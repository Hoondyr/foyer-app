import Core
import Foundation
import Testing
import TestSupport
@testable import TracearrCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@Suite struct TracearrClientTests {
    let host = uniqueHost()
    let http = HTTPClient(session: StubURLProtocol.session())
    var base: URL { URL(string: "https://\(host)/tracearr/")! }
    var client: TracearrClient { TracearrClient(http: http, baseURL: base, key: "trr_pub_x") }

    func data(_ name: String) throws -> Data { try fixture(name, in: .module) }

    func query(_ request: URLRequest?) -> [String: String] {
        let items = request?.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? []
        return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
    }

    @Test func sendsBearerNotApiKey() async throws {
        StubURLProtocol.route(host: host, ["GET /tracearr/api/v2/public/servers": .json(try data("servers"))])
        _ = try await client.servers()
        let request = StubURLProtocol.requests(for: host).last
        #expect(request?.value(forHTTPHeaderField: "Authorization") == "Bearer trr_pub_x")
        #expect(request?.value(forHTTPHeaderField: "X-Api-Key") == nil)
    }

    @Test func v2Paths() async throws {
        StubURLProtocol.route(host: host, [
            "GET /tracearr/api/v2/public/servers": .json(try data("servers")),
            "GET /tracearr/api/v2/public/streams": .json(try data("streams")),
            "GET /tracearr/api/v2/public/history": .json(try data("history")),
            "GET /tracearr/api/v2/public/violations": .json(try data("violations")),
            "GET /tracearr/api/v2/public/violations/c7e1": .json(try data("violation")),
            "GET /tracearr/api/v2/public/users": .json(try data("users")),
        ])
        #expect(try await client.servers().servers.count == 3)
        #expect(try await client.streams().streams.count == 3)
        #expect(try await client.history(cursor: nil, userID: nil).items.count == 2)
        #expect(try await client.violations(cursor: nil).items.count == 2)
        #expect(try await client.violation(id: "c7e1").actions.count == 2)
        #expect(try await client.users().map(\.name) == ["Alice", "bob"])
        #expect(query(StubURLProtocol.requests(for: host).last)["pageSize"] == "100")
    }

    @Test func todayUsesV1AndTimeZone() async throws {
        StubURLProtocol.route(host: host, ["GET /tracearr/api/v1/public/stats/today": .json(try data("today"))])
        let today = try await client.today(timeZone: try #require(TimeZone(identifier: "Europe/Amsterdam")))
        #expect(today.todayPlays == 14)
        #expect(query(StubURLProtocol.requests(for: host).last)["timezone"] == "Europe/Amsterdam")
    }

    @Test func historyPassesCursorAndUser() async throws {
        StubURLProtocol.route(host: host, ["GET /tracearr/api/v2/public/history": .json(try data("history"))])
        _ = try await client.history(cursor: "abc", userID: "u1")
        let items = query(StubURLProtocol.requests(for: host).last)
        #expect(items["cursor"] == "abc")
        #expect(items["user_id"] == "u1")
        #expect(items["pageSize"] == "50")
        _ = try await client.history(cursor: nil, userID: nil)
        let first = query(StubURLProtocol.requests(for: host).last)
        #expect(first["cursor"] == nil)
        #expect(first["user_id"] == nil)
    }

    @Test func violationsPassCursor() async throws {
        StubURLProtocol.route(host: host, ["GET /tracearr/api/v2/public/violations": .json(try data("violations"))])
        _ = try await client.violations(cursor: "next")
        let items = query(StubURLProtocol.requests(for: host).last)
        #expect(items["cursor"] == "next")
        #expect(items["pageSize"] == "50")
    }

    @Test func stopPostsReason() async throws {
        let ok = Data(#"{"success":true,"sessionId":"s1","message":"Session terminated successfully"}"#.utf8)
        StubURLProtocol.route(host: host, ["POST /tracearr/api/v1/public/streams/s1/terminate": .json(ok)])
        try await client.stopStream(id: "s1", message: "Bedtime")
        let body = try #require(StubURLProtocol.lastBody(host: host, "POST /tracearr/api/v1/public/streams/s1/terminate"))
        #expect(try JSONDecoder().decode([String: String].self, from: body) == ["reason": "Bedtime"])
    }

    @Test func stopWithoutMessageSendsEmptyBody() async throws {
        let ok = Data(#"{"success":true}"#.utf8)
        StubURLProtocol.route(host: host, ["POST /tracearr/api/v1/public/streams/s1/terminate": .json(ok)])
        try await client.stopStream(id: "s1", message: "   ")
        let body = try #require(StubURLProtocol.lastBody(host: host, "POST /tracearr/api/v1/public/streams/s1/terminate"))
        #expect(try JSONDecoder().decode([String: String].self, from: body) == [:])
    }

    @Test func terminateAlreadyEnded() {
        #expect(TracearrStopError.alreadyEnded(.notFound))
        #expect(TracearrStopError.alreadyEnded(.server(status: 409, message: "Session already stopped")))
        #expect(!TracearrStopError.alreadyEnded(.server(status: 500, message: nil)))
        #expect(!TracearrStopError.alreadyEnded(.unauthorized))
    }

    @Test func unauthorizedIsAPIError() async throws {
        StubURLProtocol.route(host: host, ["GET /tracearr/api/v2/public/servers": .response(status: 401, body: Data())])
        await #expect(throws: APIError.unauthorized) { try await client.servers() }
    }

    @Test func statsPaths() async throws {
        StubURLProtocol.route(host: host, [
            "GET /tracearr/api/v1/public/activity": .json(try data("activity")),
            "GET /tracearr/api/v2/public/libraries": .json(try data("libraries")),
            "GET /tracearr/api/v2/public/top-media": .json(try data("top-media")),
            "GET /tracearr/api/v2/public/users/u1/stats": .json(try data("user-stats")),
        ])
        let zone = try #require(TimeZone(identifier: "Europe/Amsterdam"))
        #expect(try await client.activity(period: .week, timeZone: zone).quality.total == 16)
        var items = query(StubURLProtocol.requests(for: host).last)
        #expect(items["period"] == "week")
        #expect(items["timezone"] == "Europe/Amsterdam")
        #expect(try await client.libraries().count == 4)
        #expect(try await client.topMedia(kind: .shows, days: 30).count == 2)
        items = query(StubURLProtocol.requests(for: host).last)
        #expect(items["media_type"] == "show")
        #expect(items["days"] == "30")
        #expect(items["pageSize"] == "5")
        #expect(try await client.userStats(id: "u1").last30.plays == 30)
    }
}
