import Foundation
import TestSupport
import Testing
@testable import Core
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private struct Item: Decodable, Sendable, Equatable { let id: Int }

@Suite struct HTTPClientTests {
    let host = uniqueHost()
    let client = HTTPClient(session: StubURLProtocol.session())

    var connection: Connection { Connection(baseURL: URL(string: "https://\(host)/sonarr/")!, apiKey: "k") }

    func stub(status: Int = 200, body: String = "[]") {
        StubURLProtocol.register(host: host) { _ in .response(status: status, body: Data(body.utf8)) }
    }

    func stubFailure(_ code: URLError.Code) {
        StubURLProtocol.register(host: host) { _ in .failure(URLError(code)) }
    }

    @Test func buildsURLUnderSubpath() async throws {
        stub()
        let endpoint: Endpoint<[Item]> = .json(.get, "api/v3/series", query: [URLQueryItem(name: "page", value: "1")])
        _ = try await client.send(endpoint, on: connection)
        let request = try #require(StubURLProtocol.requests(for: host).last)
        #expect(request.url?.absoluteString == "https://\(host)/sonarr/api/v3/series?page=1")
    }

    @Test func sendsApiKeyHeaderNotQuery() async throws {
        stub()
        _ = try await client.send(Endpoint<[Item]>.json(.get, "api/v3/series"), on: connection)
        let request = try #require(StubURLProtocol.requests(for: host).last)
        #expect(request.value(forHTTPHeaderField: "X-Api-Key") == "k")
        #expect(request.url?.query?.lowercased().contains("apikey") != true)
    }

    @Test func sendsJSONBody() async throws {
        stub(body: "{}")
        struct Body: Encodable, Sendable { let monitored: Bool }
        _ = try await client.send(Endpoint<JSONValue>.raw(.put, "api/v3/series/1", body: Body(monitored: false)), on: connection)
        let request = try #require(StubURLProtocol.requests(for: host).last)
        #expect(request.httpMethod == "PUT")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let sent = try JSONDecoder().decode(JSONValue.self, from: try #require(request.httpBody))
        #expect(sent["monitored"] == .bool(false))
    }

    @Test func patchMethodIsSent() async throws {
        stub(body: "")
        _ = try await client.send(Endpoint<EmptyResponse>.empty(.patch, "api/movies"), on: connection)
        let request = try #require(StubURLProtocol.requests(for: host).last)
        #expect(request.httpMethod == "PATCH")
    }

    @Test func sendsFormBody() async throws {
        stub(body: "")
        let fields = [URLQueryItem(name: "radarrid", value: "7"), URLQueryItem(name: "language", value: "pt+br")]
        _ = try await client.send(Endpoint<EmptyResponse>.form(.patch, "api/movies/subtitles", fields), on: connection)
        let request = try #require(StubURLProtocol.requests(for: host).last)
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")
        #expect(String(decoding: try #require(request.httpBody), as: UTF8.self) == "radarrid=7&language=pt%2Bbr")
        #expect(request.url?.query == nil)
    }

    @Test func decodesResponse() async throws {
        stub(body: #"[{"id":1},{"id":2}]"#)
        let items = try await client.send(Endpoint<[Item]>.json(.get, "api/v3/series"), on: connection)
        #expect(items == [Item(id: 1), Item(id: 2)])
    }

    @Test func emptyResponseAcceptsEmptyBody() async throws {
        stub(body: "")
        _ = try await client.send(Endpoint<EmptyResponse>.empty(.delete, "api/v3/queue/1"), on: connection)
    }

    @Test func maps401ToUnauthorized() async {
        stub(status: 401, body: "")
        await #expect(throws: APIError.unauthorized) {
            try await client.send(Endpoint<[Item]>.json(.get, "api/v3/series"), on: connection)
        }
    }

    @Test func maps404ToNotFound() async {
        stub(status: 404, body: "")
        await #expect(throws: APIError.notFound) {
            try await client.send(Endpoint<[Item]>.json(.get, "api/v3/series/9"), on: connection)
        }
    }

    // Bazarr sends its error as a bare JSON string.
    @Test(arguments: [#"[{"errorMessage":"boom"}]"#, #"{"message":"boom"}"#, #""boom""#])
    func maps500WithMessage(body: String) async {
        stub(status: 500, body: body)
        await #expect(throws: APIError.server(status: 500, message: "boom")) {
            try await client.send(Endpoint<[Item]>.json(.get, "api/v3/series"), on: connection)
        }
    }

    @Test func mapsServerErrorWithoutMessage() async {
        stub(status: 502, body: "<html>bad gateway</html>")
        await #expect(throws: APIError.server(status: 502, message: nil)) {
            try await client.send(Endpoint<[Item]>.json(.get, "api/v3/series"), on: connection)
        }
    }

    @Test func mapsCannotConnectToUnreachable() async throws {
        stubFailure(.cannotConnectToHost)
        do {
            _ = try await client.send(Endpoint<[Item]>.json(.get, "api/v3/series"), on: connection)
            Issue.record("expected an error")
        } catch {
            guard case .unreachable = error else { Issue.record("got \(error)"); return }
        }
    }

    @Test func mapsTimeout() async {
        stubFailure(.timedOut)
        await #expect(throws: APIError.timedOut) {
            try await client.send(Endpoint<[Item]>.json(.get, "api/v3/series"), on: connection)
        }
    }

    @Test func decodingFailureIsDecodingError() async throws {
        stub(body: #"{"not":"an array"}"#)
        do {
            _ = try await client.send(Endpoint<[Item]>.json(.get, "api/v3/series"), on: connection)
            Issue.record("expected an error")
        } catch {
            guard case .decoding = error else { Issue.record("got \(error)"); return }
        }
    }

    @Test func userMessages() {
        #expect(APIError.unauthorized.userMessage == "API key rejected")
        #expect(APIError.unreachable("x").userMessage == "Can't reach server")
    }

    @Test func emptyKeySendsNoApiKeyHeader() async throws {
        stub()
        let bare = Connection(baseURL: URL(string: "https://\(host)/")!, apiKey: "")
        _ = try await client.send(Endpoint<[Item]>.json(.get, "api/x"), on: bare)
        let request = try #require(StubURLProtocol.requests(for: host).last)
        #expect(request.value(forHTTPHeaderField: "X-Api-Key") == nil)
    }

    @Test func endpointHeadersAreSent() async throws {
        stub()
        var endpoint = Endpoint<[Item]>.json(.get, "api/x")
        endpoint.headers = ["Authorization": "tok"]
        _ = try await client.send(endpoint, on: connection)
        let request = try #require(StubURLProtocol.requests(for: host).last)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "tok")
        #expect(request.value(forHTTPHeaderField: "X-Api-Key") == "k")
    }
}

@Suite struct HTTPClientTimeoutTests {
    let connection = Connection(baseURL: URL(string: "https://h/")!, apiKey: "k")

    @Test func endpointTimeoutOverridesDefault() throws {
        let client = HTTPClient(session: StubURLProtocol.session())
        var long = Endpoint<JSONValue>.raw(.get, "api/v3/release")
        long.timeout = 120
        #expect(try client.makeRequest(long, on: connection).timeoutInterval == 120)
        #expect(try client.makeRequest(Endpoint<JSONValue>.raw(.get, "x"), on: connection).timeoutInterval == 15)
    }

    @Test func unreachableKeepsTheNetworkErrorCode() {
        let error = HTTPClient.map(URLError(.cannotConnectToHost))
        #expect(error.detailedMessage.hasPrefix("Can't reach server: "))
        #expect(error.detailedMessage.hasSuffix("(URL error -1004)"))
    }

    @Test func timeoutDetailNamesTheCode() {
        #expect(APIError.timedOut.detailedMessage == "The server took too long to respond (URL error -1001)")
    }

    @Test func otherErrorsHaveNoExtraDetail() {
        #expect(APIError.unauthorized.detailedMessage == "API key rejected")
    }

    @Test func apiRequestsAlwaysAskTheServer() throws {
        let client = HTTPClient(session: StubURLProtocol.session())
        #expect(try client.makeRequest(Endpoint<JSONValue>.raw(.get, "api/v3/series"), on: connection).cachePolicy == .reloadIgnoringLocalCacheData)
    }
}
