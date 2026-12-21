import Core
import Foundation
import Testing
import TestSupport
@testable import BeszelCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Counts sign-ins and answers data calls from a script, for token-expiry tests.
final class Script: @unchecked Sendable {
    private let lock = NSLock()
    private var dataReplies: [Int]
    private(set) var signIns = 0

    init(dataStatuses: [Int]) { dataReplies = dataStatuses }

    func nextDataStatus() -> Int { lock.withLock { dataReplies.isEmpty ? 200 : dataReplies.removeFirst() } }
    func signedIn() { lock.withLock { signIns += 1 } }
    var signInCount: Int { lock.withLock { signIns } }
}

@Suite struct BeszelClientTests {
    let host = uniqueHost()
    let http = HTTPClient(session: StubURLProtocol.session())
    var base: URL { URL(string: "https://\(host)/beszel/")! }

    func client(_ secret: LoginSecret) -> BeszelClient {
        BeszelClient(http: http, connection: Connection(baseURL: base, apiKey: secret.encoded()), session: BeszelSession())
    }

    func data(_ name: String) throws -> Data { try fixture(name, in: .module) }

    @Test func signsInWithPasswordThenSendsToken() async throws {
        StubURLProtocol.route(host: host, [
            "POST /beszel/api/collections/users/auth-with-password": .json(try data("auth")),
            "GET /beszel/api/collections/systems/records": .json(try data("systems")),
        ])
        let systems = try await client(.password(email: "a@b.c", password: "pw")).systems()
        #expect(systems.count == 3)
        let requests = StubURLProtocol.requests(for: host)
        let body = try #require(StubURLProtocol.lastBody(host: host, "POST /beszel/api/collections/users/auth-with-password"))
        let sent = try JSONDecoder().decode([String: String].self, from: body)
        #expect(sent == ["identity": "a@b.c", "password": "pw"])
        let list = try #require(requests.last)
        #expect(list.value(forHTTPHeaderField: "Authorization") == "eyJhbGciOiJIUzI1NiJ9.signed-in")
        #expect(requests.allSatisfy { $0.value(forHTTPHeaderField: "X-Api-Key") == nil })
    }

    @Test func apiKeyModeSkipsSignIn() async throws {
        StubURLProtocol.route(host: host, ["GET /beszel/api/collections/systems/records": .json(try data("systems"))])
        _ = try await client(.token("key123")).systems()
        let requests = StubURLProtocol.requests(for: host)
        #expect(requests.count == 1)
        #expect(requests.first?.value(forHTTPHeaderField: "Authorization") == "key123")
    }

    @Test func expiredTokenSignsInOnceAndRetries() async throws {
        let script = Script(dataStatuses: [401, 200])
        let auth = try data("auth"), systems = try data("systems")
        StubURLProtocol.register(host: host) { request in
            if request.url?.path.hasSuffix("auth-with-password") == true {
                script.signedIn()
                return .json(auth)
            }
            let status = script.nextDataStatus()
            return .response(status: status, body: status == 200 ? systems : Data())
        }
        let beszel = client(.password(email: "a@b.c", password: "pw"))
        #expect(try await beszel.systems().count == 3)
        #expect(script.signInCount == 2)
    }

    @Test func secondUnauthorizedStops() async throws {
        let script = Script(dataStatuses: [401, 401, 401])
        let auth = try data("auth")
        StubURLProtocol.register(host: host) { request in
            if request.url?.path.hasSuffix("auth-with-password") == true {
                script.signedIn()
                return .json(auth)
            }
            return .response(status: script.nextDataStatus(), body: Data())
        }
        await #expect(throws: APIError.server(status: 401, message: "Email or password rejected. Accounts that sign in with OAuth or a one-time code need a Beszel API key.")) {
            _ = try await client(.password(email: "a@b.c", password: "pw")).systems()
        }
        #expect(script.signInCount == 2)
    }

    @Test func wrongPasswordIsRejectedWithAdvice() async throws {
        StubURLProtocol.route(host: host, [
            "POST /beszel/api/collections/users/auth-with-password": .json(Data(#"{"status":400,"message":"Failed to authenticate.","data":{}}"#.utf8), status: 400),
        ])
        await #expect(throws: BeszelSession.rejected) {
            _ = try await client(.password(email: "a@b.c", password: "bad")).systems()
        }
    }

    @Test func apiKeyRejectedIsNotRetried() async throws {
        StubURLProtocol.route(host: host, ["GET /beszel/api/collections/systems/records": .json(Data(), status: 401)])
        await #expect(throws: APIError.unauthorized) {
            _ = try await client(.token("old")).systems()
        }
        #expect(StubURLProtocol.requests(for: host).count == 1)
    }

    @Test func statsQueryForRange() async throws {
        StubURLProtocol.route(host: host, ["GET /beszel/api/collections/system_stats/records": .json(try data("system_stats_1m"))])
        let now = Date(timeIntervalSince1970: 1_765_576_800) // 2025-12-12 22:00:00 UTC
        _ = try await client(.token("k")).stats(system: "abc", range: .day, now: now)
        let url = try #require(StubURLProtocol.requests(for: host).last?.url)
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        #expect(value("filter") == "system='abc' && type='20m' && created > '2025-12-11 22:00:00.000Z'")
        #expect(value("sort") == "created")
        #expect(value("perPage") == "500")
    }

    @Test func decodesSystemsLeniently() async throws {
        StubURLProtocol.route(host: host, ["GET /beszel/api/collections/systems/records": .json(try data("systems"))])
        let systems = try await client(.token("k")).systems()
        let nas = try #require(systems.first { $0.id == "sys1nas" })
        #expect(nas.status == .up)
        #expect(nas.info.cpu == 31.2)
        #expect(nas.info.temperature == 54)
        #expect(nas.info.uptime == 1_036_800)
        #expect(nas.info.containers == [23, 1])
        #expect(nas.updated != nil)
        let lab = try #require(systems.first { $0.id == "sys3new" })
        #expect(lab.status == .unknown)
        #expect(lab.info.temperature == nil)
        #expect(lab.updated == nil)
        #expect(systems.first { $0.id == "sys2pi" }?.status == .down)
    }

    @Test func decodesFullStats() async throws {
        StubURLProtocol.route(host: host, ["GET /beszel/api/collections/system_stats/records": .json(try data("system_stats_1m"))])
        let records = try await client(.token("k")).stats(system: "sys1nas", range: .hour, now: .now)
        #expect(records.count == 3)
        let full = records[0].stats
        #expect(full.cpuCores.count == 8)
        #expect(full.interfaces["eth0"]?[1] == 980_000)
        #expect(full.extraDisks["media"]?.readBytes == 20_971_520)
        #expect(full.extraDisks["backup"]?.readBytes == 1.5 * 1_048_576)
        #expect(full.extraDisks["backup"]?.displayName == "Backup Disk")
        #expect(full.temperatures["nvme0"] == 41.5)
        #expect(full.gpus["0"]?.engines["video"] == 2.4)
        #expect(full.fans["cpu_fan"] == 1250)
        #expect(full.zfsPools["tank"]?.health == "ONLINE")
        #expect(full.wifi["wlan0"] == -61)
        #expect(records[2].stats.cpu == nil)
    }

    @Test func decodesDetailsContainersAlertsDrives() async throws {
        StubURLProtocol.route(host: host, [
            "GET /beszel/api/collections/system_details/records": .json(try data("system_details")),
            "GET /beszel/api/collections/containers/records": .json(try data("containers")),
            "GET /beszel/api/collections/container_stats/records": .json(try data("container_stats")),
            "GET /beszel/api/collections/alerts/records": .json(try data("alerts")),
            "GET /beszel/api/collections/smart_devices/records": .json(try data("smart_devices")),
            "GET /beszel/api/collections/zfs_pools/records": .json(try data("zfs_pools")),
        ])
        let beszel = client(.token("k"))
        let details = try #require(try await beszel.details(system: "sys1nas"))
        #expect(details.cores == 8)
        #expect(details.osName == "Ubuntu 24.04.3 LTS")
        let containers = try await beszel.containers(system: "sys1nas")
        #expect(containers.map(\.health) == [.healthy, .none])
        let stats = try await beszel.containerStats(system: "sys1nas", range: .hour, now: .now)
        #expect(stats.first?.containers.last?.bandwidth == [0.1 * 1_048_576, 0.2 * 1_048_576])
        let alerts = try await beszel.alerts(system: "sys1nas")
        #expect(alerts.map(\.triggered) == [false, true])
        #expect(try await beszel.smartDevices(system: "sys1nas").first?.powerOnHours == 21034)
        #expect(try await beszel.zfsPools(system: "sys1nas").first?.health == "ONLINE")
    }

    @Test func versionFromInfo() async throws {
        StubURLProtocol.route(host: host, ["GET /beszel/api/beszel/info": .json(try data("info"))])
        #expect(try await client(.token("k")).version() == "0.21.2")
    }

    @Test func concurrentCallsShareOneSignIn() async throws {
        let script = Script(dataStatuses: [])
        let auth = try data("auth"), systems = try data("systems")
        StubURLProtocol.register(host: host) { request in
            if request.url?.path.hasSuffix("auth-with-password") == true {
                script.signedIn()
                return .json(auth)
            }
            return .json(systems)
        }
        let beszel = client(.password(email: "a@b.c", password: "pw"))
        async let a = beszel.systems()
        async let b = beszel.systems()
        async let c = beszel.systems()
        _ = try await (a, b, c)
        #expect(script.signInCount == 1)
    }
}
