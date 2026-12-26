import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
import TestSupport
@testable import Core

@Suite struct RedirectRuleTests {
    func request(_ url: String, method: String = "GET", body: Data? = nil) -> URLRequest {
        var request = URLRequest(url: URL(string: url)!)
        request.httpMethod = method
        request.httpBody = body
        request.setValue("secret", forHTTPHeaderField: "X-Api-Key")
        request.setValue("token", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    func followed(_ from: String, _ to: String) -> URLRequest? {
        RedirectRule.follow(request(to), from: request(from))
    }

    @Test(arguments: [
        ("https://nas.test/a", "https://nas.test/b"),
        ("https://nas.test/a", "https://NAS.test:443/b"),
        ("http://nas.test:8989/a", "http://nas.test:8989/login"),
    ])
    func sameServerKeepsTheKey(from: String, to: String) {
        #expect(followed(from, to)?.value(forHTTPHeaderField: "X-Api-Key") == "secret")
    }

    /// A reverse proxy sending http to https on the same host.
    @Test func upgradeToHTTPSKeepsTheKey() {
        #expect(followed("http://nas.test/a", "https://nas.test/a")?.value(forHTTPHeaderField: "X-Api-Key") == "secret")
    }

    @Test(arguments: [
        ("https://nas.test/a", "https://login.test/a"),
        ("https://nas.test/a", "http://nas.test/a"),
        ("http://nas.test:8989/a", "http://nas.test:9000/a"),
        ("http://nas.test:8989/a", "https://nas.test/a"),
    ])
    func anotherServerGetsNoSecrets(from: String, to: String) throws {
        let next = try #require(followed(from, to))
        #expect(next.value(forHTTPHeaderField: "X-Api-Key") == nil)
        #expect(next.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(next.value(forHTTPHeaderField: "Accept") == "application/json")
        #expect(next.url?.absoluteString == to)
    }

    /// 307 and 308 send the body again, which may hold a login.
    @Test func aBodyNeverGoesToAnotherServer() {
        let login = request("https://nas.test/login", method: "POST", body: Data("password".utf8))
        let away = request("https://other.test/login", method: "POST", body: Data("password".utf8))
        let same = request("https://nas.test/login2", method: "POST", body: Data("password".utf8))
        #expect(RedirectRule.follow(away, from: login) == nil)
        #expect(RedirectRule.follow(same, from: login)?.httpBody == Data("password".utf8))
    }

    #if canImport(Darwin)
    /// Through a real session: the guard is asked, and the other host sees no key.
    @Test func sessionDropsTheKeyOnTheWay() async throws {
        let home = uniqueHost()
        let away = uniqueHost()
        StubURLProtocol.register(host: home) { _ in .redirect(to: URL(string: "https://\(away)/portal")!) }
        StubURLProtocol.register(host: away) { _ in .json(Data("{}".utf8)) }
        let session = StubURLProtocol.session(delegate: RedirectGuard())
        _ = try await session.data(for: request("https://\(home)/api"))
        let seen = try #require(StubURLProtocol.requests(for: away).first)
        #expect(seen.value(forHTTPHeaderField: "X-Api-Key") == nil)
    }

    @Test func appSessionGuardsRedirects() {
        #expect(URLSession.foyer.delegate is any URLSessionTaskDelegate)
    }
    #endif
}
