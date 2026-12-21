import Foundation
import Testing
@testable import Core

private struct FakeStatus: ServiceStatusSource {
    var info: Result<ServerVersionInfo, APIError> = .success(ServerVersionInfo(version: "4.0.15", update: nil))
    var health: Result<[HealthEntry], APIError> = .success([])
    func versionInfo() async throws(APIError) -> ServerVersionInfo { try info.get() }
    func healthWarnings() async throws(APIError) -> [HealthEntry] { try health.get() }
}

private struct FakeConnections: ConnectionProvider {
    var routes: [UUID: URL] = [:]
    var failures: [UUID: APIError] = [:]
    func connection(for instance: ServiceInstance) async throws(APIError) -> Connection {
        if let failure = failures[instance.id] { throw failure }
        return Connection(baseURL: routes[instance.id] ?? instance.baseURL, apiKey: "k")
    }
}

private struct OverviewProber: URLProber {
    var answering: Set<URL>
    func answers(_ baseURL: URL, timeout: Duration) async -> Bool { answering.contains(baseURL) }
    func answers(_ baseURL: URL, rule: ProbeRule, timeout: Duration) async -> Bool { answering.contains(baseURL) }
}

/// Each call is 42 ms after the previous one.
private final class SteppingClock: @unchecked Sendable {
    private let lock = NSLock()
    private var next = ContinuousClock.now
    func now() -> ContinuousClock.Instant {
        lock.withLock { defer { next = next.advanced(by: .milliseconds(42)) }; return next }
    }
}

private func entry(_ source: String, _ type: String, _ message: String) -> HealthEntry {
    try! JSONDecoder().decode(HealthEntry.self, from: Data(#"{"source":"\#(source)","type":"\#(type)","message":"\#(message)"}"#.utf8))
}

@MainActor @Suite struct OverviewModelTests {
    let sonarr = ServiceInstance(kindID: "sonarr", name: "Sonarr", baseURL: URL(string: "http://s.test")!)
    let radarr = ServiceInstance(kindID: "radarr", name: "Radarr", baseURL: URL(string: "http://r.test")!)
    let beszel = ServiceInstance(kindID: "beszel", name: "Beszel", baseURL: URL(string: "http://b.test")!)

    private func model(_ servers: [OverviewServer], answering: Set<URL>, connections: FakeConnections = FakeConnections(), clock: SteppingClock = SteppingClock()) -> OverviewModel {
        OverviewModel(servers: servers, connections: connections, prober: OverviewProber(answering: answering), now: { clock.now() })
    }

    @Test func rowsInInputOrder() async {
        let m = model([
            OverviewServer(instance: radarr, probe: .arrPing(), status: FakeStatus()),
            OverviewServer(instance: sonarr, probe: .arrPing(), status: FakeStatus()),
        ], answering: [radarr.baseURL, sonarr.baseURL])
        await m.load()
        #expect(m.rows.map(\.server.name) == ["Radarr", "Sonarr"])
        #expect(m.loaded)
    }

    @Test func downServerDoesNotHideOthers() async {
        let m = model([
            OverviewServer(instance: sonarr, probe: .arrPing(), status: FakeStatus(health: .success([entry("X", "warning", "s")]))),
            OverviewServer(instance: radarr, probe: .arrPing(), status: FakeStatus(health: .success([entry("IndexerStatusCheck", "error", "r")]))),
        ], answering: [radarr.baseURL])
        await m.load()
        #expect(m.rows[0].state == .down("Not reachable"))
        #expect(m.rows[1].version == "4.0.15")
        #expect(m.warnings.map(\.message) == ["r"])
        #expect(m.warnings.first?.server == ServerTag(id: radarr.id, name: "Radarr"))
    }

    @Test func unauthorizedSaysNotSignedIn() async {
        let m = model([OverviewServer(instance: sonarr, probe: .arrPing(), status: FakeStatus())],
                      answering: [sonarr.baseURL], connections: FakeConnections(failures: [sonarr.id: .unauthorized]))
        await m.load()
        #expect(m.rows.first?.state == .down("Not signed in"))
    }

    @Test func wrongKeySaysNotSignedIn() async {
        let m = model([OverviewServer(instance: sonarr, probe: .arrPing(), status: FakeStatus(info: .failure(.unauthorized)))],
                      answering: [sonarr.baseURL])
        await m.load()
        #expect(m.rows.first?.state == .down("Not signed in"))
    }

    @Test func missingKeySaysNotSignedIn() async {
        let m = model([OverviewServer(instance: sonarr, probe: .arrPing(), status: FakeStatus())],
                      answering: [sonarr.baseURL], connections: FakeConnections(failures: [sonarr.id: .missingAPIKey]))
        await m.load()
        #expect(m.rows.first?.state == .down("Not signed in"))
    }

    @Test func versionFailureKeepsRowUp() async {
        let m = model([OverviewServer(instance: sonarr, probe: .arrPing(), status: FakeStatus(info: .failure(.decoding("x"))))],
                      answering: [sonarr.baseURL])
        await m.load()
        #expect(m.rows.first?.state == .up(milliseconds: 42))
        #expect(m.rows.first?.version == nil)
    }

    @Test func fallbackFlagged() async {
        var withFallback = sonarr
        withFallback.fallbackURL = URL(string: "https://far.test")!
        let m = model([OverviewServer(instance: withFallback, probe: .arrPing(), status: nil)],
                      answering: [withFallback.fallbackURL!],
                      connections: FakeConnections(routes: [withFallback.id: withFallback.fallbackURL!]))
        await m.load()
        #expect(m.rows.first?.usingFallback == true)
    }

    @Test func millisecondsFromClock() async {
        let m = model([OverviewServer(instance: sonarr, probe: .arrPing(), status: FakeStatus())], answering: [sonarr.baseURL])
        await m.load()
        #expect(m.rows.first?.state == .up(milliseconds: 42))
    }

    @Test func noStatusSourceStillGetsRow() async {
        let m = model([OverviewServer(instance: beszel, probe: ProbeRule(path: "api/health", expect: .healthCode200), status: nil)],
                      answering: [beszel.baseURL])
        await m.load()
        #expect(m.rows.count == 1)
        #expect(m.rows.first?.kindID == "beszel")
        #expect(m.rows.first?.version == nil)
        #expect(m.warnings.isEmpty)
    }
}
