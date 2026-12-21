import Core
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
import TestSupport
@testable import LibraryManagerCore

private struct Fixed: ConnectionProvider {
    func connection(for instance: ServiceInstance) async throws(APIError) -> Connection {
        Connection(baseURL: instance.baseURL, apiKey: "k")
    }
}

@Suite struct ArrStatusSourceTests {
    private func source(host: String, version: APIVersion = .v3) -> ArrStatusSource {
        let instance = ServiceInstance(kindID: "sonarr", name: "S", baseURL: URL(string: "http://\(host)")!)
        return ArrStatusSource(http: HTTPClient(session: StubURLProtocol.session()), instance: instance, connections: Fixed(), version: version)
    }

    private func serve(_ host: String, updates: String) {
        StubURLProtocol.register(host: host) { request in
            let path = request.url?.path ?? ""
            let body = path.hasSuffix("system/status") ? #"{"version":"4.0.15.2941"}"#
                : path.hasSuffix("update") ? updates
                : path.hasSuffix("health") ? #"[{"source":"IndexerStatusCheck","type":"warning","message":"m","wikiUrl":"https://wiki.servarr.com/x"}]"#
                : "{}"
            return .response(status: 200, body: Data(body.utf8), headers: ["Content-Type": "application/json"])
        }
    }

    @Test func updateAvailableFromLatestNotInstalled() async throws {
        let host = uniqueHost()
        serve(host, updates: #"[{"version":"4.0.16.1","latest":true,"installed":false,"installable":true},{"version":"4.0.15.2941","latest":false,"installed":true}]"#)
        let info = try await source(host: host).versionInfo()
        #expect(info == ServerVersionInfo(version: "4.0.15.2941", update: "4.0.16.1"))
    }

    @Test func noUpdateWhenLatestInstalled() async throws {
        let host = uniqueHost()
        serve(host, updates: #"[{"version":"4.0.15.2941","latest":true,"installed":true}]"#)
        let info = try await source(host: host).versionInfo()
        #expect(info.update == nil)
    }

    @Test func lidarrUsesV1Paths() async throws {
        let host = uniqueHost()
        serve(host, updates: "[]")
        let lidarr = source(host: host, version: .v1)
        _ = try await lidarr.versionInfo()
        let health = try await lidarr.healthWarnings()
        #expect(health.count == 1)
        let paths = Set(StubURLProtocol.requests(for: host).compactMap { $0.url?.path })
        #expect(paths == ["/api/v1/system/status", "/api/v1/update", "/api/v1/health"])
    }
}
