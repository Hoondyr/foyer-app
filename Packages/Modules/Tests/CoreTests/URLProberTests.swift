import Foundation
import Testing
import TestSupport
@testable import Core

@Suite struct URLProberTests {
    let host = uniqueHost()
    var prober: HTTPProber { HTTPProber(session: StubURLProtocol.session()) }
    var base: URL { URL(string: "https://\(host)/sonarr/")! }

    @Test func proberAcceptsSuccess() async throws {
        StubURLProtocol.route(host: host, ["GET /sonarr/ping": .json(Data(#"{"status":"OK"}"#.utf8))])
        #expect(await prober.answers(base))
        let request = try #require(StubURLProtocol.requests(for: host).last)
        #expect(request.timeoutInterval == 2)
        #expect(request.value(forHTTPHeaderField: "X-Api-Key") == nil)
    }

    @Test func proberRejectsErrorAndRedirectPages() async {
        StubURLProtocol.route(host: host, ["GET /sonarr/ping": .json(Data(), status: 500)])
        #expect(await !prober.answers(base))
        StubURLProtocol.route(host: host, ["GET /sonarr/ping": .json(Data(), status: 302)])
        #expect(await !prober.answers(base))
    }

    @Test func proberRejectsUnreachable() async {
        StubURLProtocol.register(host: host) { _ in .failure(URLError(.timedOut)) }
        #expect(await !prober.answers(base))
    }

    @Test func proberRejectsPagesThatAreNotTheServer() async {
        // A router or captive page that answers 200 for any path.
        StubURLProtocol.route(host: host, ["GET /sonarr/ping": .json(Data("<html>Log in</html>".utf8))])
        #expect(await !prober.answers(base))
    }

    @Test func proberRejectsMissingRoute() async {
        StubURLProtocol.route(host: host, [:])
        #expect(await !prober.answers(base))
    }

    @Test func proberUsesTheGivenTimeout() async throws {
        StubURLProtocol.route(host: host, ["GET /sonarr/ping": .json(Data(#"{"status":"OK"}"#.utf8))])
        #expect(await prober.answers(base, timeout: .seconds(8)))
        #expect(try #require(StubURLProtocol.requests(for: host).last).timeoutInterval == 8)
    }

    @Test func checkExplainsSuccess() async {
        StubURLProtocol.route(host: host, ["GET /sonarr/ping": .json(Data(#"{"status":"OK"}"#.utf8))])
        let result = await prober.check(base, timeout: .seconds(8))
        #expect(result.answered)
        #expect(result.detail.hasPrefix("Answered in "))
    }

    @Test func checkExplainsHTTPStatus() async {
        StubURLProtocol.route(host: host, ["GET /sonarr/ping": .json(Data(), status: 401)])
        let result = await prober.check(base, timeout: .seconds(8))
        #expect(!result.answered)
        #expect(result.detail == "HTTP 401 from /ping")
    }

    @Test func checkExplainsWrongReply() async {
        StubURLProtocol.route(host: host, ["GET /sonarr/ping": .json(Data("<html>Log in</html>".utf8))])
        let result = await prober.check(base, timeout: .seconds(8))
        #expect(result.detail == "/ping didn't return the server's reply")
    }

    @Test func checkExplainsNetworkError() async {
        StubURLProtocol.register(host: host) { _ in .failure(URLError(.cannotFindHost)) }
        let result = await prober.check(base, timeout: .seconds(8))
        #expect(!result.answered)
        #expect(result.detail.hasPrefix("URL error -1003 after "))
    }

    @Test func probeNeverUsesASavedReply() async throws {
        // A reply saved at home made the home address look reachable away from home.
        StubURLProtocol.route(host: host, ["GET /sonarr/ping": .json(Data(#"{"status":"OK"}"#.utf8))])
        _ = await prober.check(base, timeout: .seconds(2))
        let request = try #require(StubURLProtocol.requests(for: host).last)
        #expect(request.cachePolicy == .reloadIgnoringLocalAndRemoteCacheData)
    }
}
