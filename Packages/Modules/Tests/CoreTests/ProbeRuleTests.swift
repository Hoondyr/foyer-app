import Foundation
import Testing
import TestSupport
@testable import Core

@Suite struct ProbeRuleTests {
    let host = uniqueHost()
    var prober: HTTPProber { HTTPProber(session: StubURLProtocol.session()) }
    var base: URL { URL(string: "https://\(host)/beszel/")! }

    @Test func arrPingPaths() {
        #expect(ProbeRule.arrPing().path == "ping")
        #expect(ProbeRule.arrPing(prefix: "api/system").path == "api/system/ping")
        #expect(ProbeRule.arrPing().expect == .statusOK)
    }

    @Test func arrPingAcceptsStatusOKOnly() async {
        StubURLProtocol.route(host: host, ["GET /beszel/ping": .json(Data(#"{"status":"OK"}"#.utf8))])
        #expect(await prober.answers(base, rule: .arrPing(), timeout: .seconds(2)))
        StubURLProtocol.route(host: host, ["GET /beszel/ping": .json(Data("<html></html>".utf8))])
        #expect(await !prober.answers(base, rule: .arrPing(), timeout: .seconds(2)))
    }

    @Test func bazarrPrefixProbesUnderApiSystem() async throws {
        StubURLProtocol.route(host: host, ["GET /beszel/api/system/ping": .json(Data(#"{"status":"OK"}"#.utf8))])
        #expect(await prober.answers(base, rule: .arrPing(prefix: "api/system"), timeout: .seconds(2)))
        let request = try #require(StubURLProtocol.requests(for: host).last)
        #expect(request.url?.path == "/beszel/api/system/ping")
    }

    @Test func healthRuleAcceptsPocketBaseHealth() async {
        let rule = ProbeRule(path: "api/health", expect: .healthCode200)
        StubURLProtocol.route(host: host, ["GET /beszel/api/health": .json(Data(#"{"code":200,"message":"API is healthy.","data":{}}"#.utf8))])
        #expect(await prober.answers(base, rule: rule, timeout: .seconds(2)))
        StubURLProtocol.route(host: host, ["GET /beszel/api/health": .json(Data(#"{"status":"OK"}"#.utf8))])
        #expect(await !prober.answers(base, rule: rule, timeout: .seconds(2)))
    }

    @Test func versionAcceptsPortainerStatus() {
        #expect(HTTPProber.accepts(Data(#"{"Version":"2.27.0","InstanceID":"x"}"#.utf8), .version))
        #expect(!HTTPProber.accepts(Data(#"{"Version":""}"#.utf8), .version))
        #expect(!HTTPProber.accepts(Data(#"{"status":"OK"}"#.utf8), .version))
    }

    @Test func versionAcceptsSeerrStatus() {
        #expect(HTTPProber.accepts(Data(#"{"version":"3.5.2","commitTag":"x","restartRequired":false}"#.utf8), .version))
        #expect(!HTTPProber.accepts(Data(#"{"version":""}"#.utf8), .version))
    }

    @Test func healthCheckExplainsWrongReply() async {
        let rule = ProbeRule(path: "api/health", expect: .healthCode200)
        StubURLProtocol.route(host: host, ["GET /beszel/api/health": .json(Data("<html>Log in</html>".utf8))])
        let result = await prober.check(base, rule: rule, timeout: .seconds(2))
        #expect(!result.answered)
        #expect(result.detail == "/api/health didn't return the server's reply")
    }

    @Test func kindDefaultsKeepTodaysProbe() {
        let sonarr = ServiceKind(id: "sonarr", displayName: "Sonarr", systemImage: "tv", defaultPort: 8989)
        #expect(sonarr.probe == .arrPing())
        #expect(sonarr.signIn == .apiKey)
        let bazarr = ServiceKind(id: "bazarr", displayName: "Bazarr", systemImage: "c", defaultPort: 6767, probePrefix: "api/system")
        #expect(bazarr.probe == .arrPing(prefix: "api/system"))
        let beszel = ServiceKind(id: "beszel", displayName: "Beszel", systemImage: "g", defaultPort: 8090,
                                 signIn: .emailPassword, probe: ProbeRule(path: "api/health", expect: .healthCode200))
        #expect(beszel.probe.path == "api/health")
        #expect(beszel.signIn == .emailPassword)
    }
}

@Suite struct LoginSecretTests {
    @Test func passwordRoundTrip() {
        let secret = LoginSecret.password(email: "a@b.c", password: #"p"w{x}"#)
        #expect(LoginSecret.decode(secret.encoded()) == secret)
    }

    @Test func plainKeyDecodesAsToken() {
        #expect(LoginSecret.decode("abc123") == .token("abc123"))
        #expect(LoginSecret.decode(#"{"other":1}"#) == .token(#"{"other":1}"#))
    }

    @Test func tokenEncodesAsItself() {
        #expect(LoginSecret.token("abc").encoded() == "abc")
    }
}
