import Foundation
import Testing
@testable import Core

actor FakeProber: URLProber {
    var answering: Set<URL>
    private(set) var calls: [URL] = []
    private(set) var timeouts: [URL: Duration] = [:]
    private(set) var inFlight = 0
    private(set) var mostInFlight = 0
    let delay: Duration?
    let delays: [URL: Duration]

    init(answering: Set<URL>, delay: Duration? = nil, delays: [URL: Duration] = [:]) {
        self.answering = answering
        self.delay = delay
        self.delays = delays
    }

    /// Answers after the URL's delay, like a server that slow; gives up at the timeout like a request would.
    func answers(_ baseURL: URL, timeout: Duration) async -> Bool {
        calls.append(baseURL)
        timeouts[baseURL] = timeout
        inFlight += 1
        mostInFlight = max(mostInFlight, inFlight)
        defer { inFlight -= 1 }
        let wait = delays[baseURL] ?? delay ?? .zero
        if wait > timeout {
            try? await Task.sleep(for: timeout)
            return false
        }
        if wait > .zero { try? await Task.sleep(for: wait) }
        return answering.contains(baseURL)
    }

    func set(_ urls: Set<URL>) { answering = urls }
    func resetCalls() { calls = [] }
}

final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current = ContinuousClock.now
    var now: ContinuousClock.Instant { lock.withLock { current } }
    func advance(_ duration: Duration) { lock.withLock { current += duration } }
}

final class RouteLog: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [(UUID, URL)] = []
    func add(_ id: UUID, _ url: URL) { lock.withLock { entries.append((id, url)) } }
    var all: [(UUID, URL)] { lock.withLock { entries } }
}

@Suite struct FailoverConnectionProviderTests {
    let main = URL(string: "http://192.168.1.5:8989/")!
    let remote = URL(string: "https://sonarr.example.com/")!
    let secrets = InMemorySecretStore()
    let clock = TestClock()
    let routes = RouteLog()

    func instance(fallback: URL?) throws -> ServiceInstance {
        let instance = ServiceInstance(kindID: "sonarr", name: "S", baseURL: main, fallbackURL: fallback)
        try secrets.setSecret("key", for: instance.id.uuidString)
        return instance
    }

    func provider(_ prober: FakeProber) -> FailoverConnectionProvider {
        let clock = clock
        let routes = routes
        return FailoverConnectionProvider(
            secrets: secrets, prober: prober, recheckAfter: .seconds(30),
            mainWindow: .milliseconds(100), fallbackWindow: .milliseconds(800),
            now: { clock.now }, onRouteChange: { routes.add($0, $1) }
        )
    }

    @Test func probesUnderKindPrefix() async throws {
        let mainProbe = main.appending(path: "api/system")
        let remoteProbe = remote.appending(path: "api/system")
        let prober = FakeProber(answering: [remoteProbe])
        let provider = FailoverConnectionProvider(
            secrets: secrets, prober: prober, mainWindow: .milliseconds(100), fallbackWindow: .milliseconds(800),
            probeRule: { $0 == "bazarr" ? .arrPing(prefix: "api/system") : .arrPing() }
        )
        let target = ServiceInstance(kindID: "bazarr", name: "B", baseURL: main, fallbackURL: remote)
        try secrets.setSecret("key", for: target.id.uuidString)
        let connection = try await provider.connection(for: target)
        #expect(connection.baseURL == remote)
        #expect(Set(await prober.calls) == [mainProbe, remoteProbe])
    }

    @Test func noPrefixProbesBaseURL() async throws {
        let prober = FakeProber(answering: [remote])
        let provider = FailoverConnectionProvider(
            secrets: secrets, prober: prober, mainWindow: .milliseconds(100), fallbackWindow: .milliseconds(800),
            probeRule: { $0 == "bazarr" ? .arrPing(prefix: "api/system") : .arrPing() }
        )
        #expect(try await provider.connection(for: try instance(fallback: remote)).baseURL == remote)
        #expect(Set(await prober.calls) == [main, remote])
    }

    @Test func noFallbackNeverProbes() async throws {
        let prober = FakeProber(answering: [])
        let connection = try await provider(prober).connection(for: try instance(fallback: nil))
        #expect(connection.baseURL == main)
        #expect(connection.apiKey == "key")
        #expect(await prober.calls.isEmpty)
    }

    @Test func mainAnswersUsesMain() async throws {
        let prober = FakeProber(answering: [main, remote])
        let provider = provider(prober)
        let target = try instance(fallback: remote)
        #expect(try await provider.connection(for: target).baseURL == main)
        #expect(await prober.calls.contains(main))
        #expect(await provider.activeURL(for: target.id) == main)
    }

    @Test func mainSilentUsesFallback() async throws {
        let prober = FakeProber(answering: [remote])
        #expect(try await provider(prober).connection(for: try instance(fallback: remote)).baseURL == remote)
        #expect(Set(await prober.calls) == [main, remote])
    }

    @Test func neitherAnswersUsesMain() async throws {
        let prober = FakeProber(answering: [])
        #expect(try await provider(prober).connection(for: try instance(fallback: remote)).baseURL == main)
    }

    @Test func missingKeyThrows() async {
        let prober = FakeProber(answering: [main])
        let target = ServiceInstance(kindID: "sonarr", name: "S", baseURL: main, fallbackURL: remote)
        await #expect(throws: APIError.missingAPIKey) { try await provider(prober).connection(for: target) }
    }

    @Test func remembersFor30Seconds() async throws {
        let prober = FakeProber(answering: [remote])
        let provider = provider(prober)
        let target = try instance(fallback: remote)
        _ = try await provider.connection(for: target)
        await prober.resetCalls()
        clock.advance(.seconds(10))
        #expect(try await provider.connection(for: target).baseURL == remote)
        #expect(await prober.calls.isEmpty)
    }

    @Test func rechecksRememberedFirstAfter30Seconds() async throws {
        let prober = FakeProber(answering: [remote])
        let provider = provider(prober)
        let target = try instance(fallback: remote)
        _ = try await provider.connection(for: target)
        await prober.resetCalls()
        clock.advance(.seconds(31))
        #expect(try await provider.connection(for: target).baseURL == remote)
        #expect(await prober.calls == [remote])
    }

    @Test func networkChangeTriesMainFirstSoHomeWins() async throws {
        let prober = FakeProber(answering: [remote])
        let provider = provider(prober)
        let target = try instance(fallback: remote)
        _ = try await provider.connection(for: target)
        await prober.resetCalls()
        await prober.set([main, remote])
        await provider.markStale()
        #expect(try await provider.connection(for: target).baseURL == main)
        #expect(await prober.calls.contains(main))
    }

    @Test func staleDuringProbeIsCheckedAgain() async throws {
        let prober = FakeProber(answering: [main, remote], delay: .milliseconds(100))
        let provider = provider(prober)
        let target = try instance(fallback: remote)
        async let first = provider.connection(for: target)
        try await Task.sleep(for: .milliseconds(30))
        await provider.markStale()
        _ = try await first
        await prober.resetCalls()
        _ = try await provider.connection(for: target)
        #expect(await prober.calls.contains(main))
    }

    @Test func editedURLsDoNotJoinAnOldProbe() async throws {
        let prober = FakeProber(answering: [remote], delay: .milliseconds(100))
        let provider = provider(prober)
        let original = try instance(fallback: remote)
        async let first = provider.connection(for: original)
        try await Task.sleep(for: .milliseconds(30))
        let other = URL(string: "https://other.example.com/")!
        var target = original
        target.fallbackURL = other
        await prober.set([other])
        #expect(try await provider.connection(for: target).baseURL == other)
        _ = try await first
    }

    @Test func changedURLsForgetOldChoice() async throws {
        let prober = FakeProber(answering: [remote])
        let provider = provider(prober)
        var target = try instance(fallback: remote)
        _ = try await provider.connection(for: target)
        await prober.resetCalls()
        let other = URL(string: "https://other.example.com/")!
        target.fallbackURL = other
        await prober.set([main, other])
        #expect(try await provider.connection(for: target).baseURL == main)
        #expect(await prober.calls.contains(main))
        #expect(!(await prober.calls.contains(remote)))
    }

    @Test func concurrentCallsShareOneProbe() async throws {
        let prober = FakeProber(answering: [remote], delay: .milliseconds(50))
        let provider = provider(prober)
        let target = try instance(fallback: remote)
        try await withThrowingTaskGroup(of: URL.self) { group in
            for _ in 0..<5 {
                group.addTask { try await provider.connection(for: target).baseURL }
            }
            for try await url in group { #expect(url == remote) }
        }
        let calls = await prober.calls
        #expect(calls.filter { $0 == main }.count == 1)
        #expect(calls.filter { $0 == remote }.count == 1)
    }

    @Test func routeChangeCallbackFiresOnSwitch() async throws {
        let prober = FakeProber(answering: [main, remote])
        let provider = provider(prober)
        let target = try instance(fallback: remote)
        _ = try await provider.connection(for: target)
        #expect(routes.all.isEmpty)
        await prober.set([remote])
        await provider.markStale()
        #expect(try await provider.connection(for: target).baseURL == remote)
        #expect(routes.all.count == 1)
        #expect(routes.all.first?.0 == target.id)
        #expect(routes.all.first?.1 == remote)
    }

    @Test func slowFallbackStillWins() async throws {
        // A VPN address can take seconds to answer the first time (DNS plus the tunnel handshake).
        let prober = FakeProber(answering: [remote], delays: [main: .seconds(5), remote: .milliseconds(300)])
        let provider = provider(prober)
        #expect(try await provider.connection(for: try instance(fallback: remote)).baseURL == remote)
        #expect(await prober.timeouts[main] == .milliseconds(100))
        #expect(await prober.timeouts[remote] == .milliseconds(800))
    }

    @Test func mainWinsWhenItAnswersInItsWindow() async throws {
        let prober = FakeProber(answering: [main, remote], delays: [main: .milliseconds(60), remote: .zero])
        #expect(try await provider(prober).connection(for: try instance(fallback: remote)).baseURL == main)
    }

    @Test func bothAreAskedAtOnce() async throws {
        let prober = FakeProber(answering: [remote], delays: [main: .seconds(5), remote: .milliseconds(50)])
        #expect(try await provider(prober).connection(for: try instance(fallback: remote)).baseURL == remote)
        #expect(await prober.mostInFlight == 2)
    }

    @Test func roundWithNoAnswerIsRetriedSoon() async throws {
        let prober = FakeProber(answering: [])
        let provider = provider(prober)
        let target = try instance(fallback: remote)
        #expect(try await provider.connection(for: target).baseURL == main)
        await prober.set([remote])
        clock.advance(.seconds(6))
        #expect(try await provider.connection(for: target).baseURL == remote)
    }
}
