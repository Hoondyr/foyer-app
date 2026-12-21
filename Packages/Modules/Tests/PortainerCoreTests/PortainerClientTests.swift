import Core
import Foundation
import Testing
import TestSupport
@testable import PortainerCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@Suite struct PortainerClientTests {
    let host = uniqueHost()
    let http = HTTPClient(session: StubURLProtocol.session())
    var base: URL { URL(string: "https://\(host)/portainer/")! }
    var client: PortainerClient { PortainerClient(http: http, connection: Connection(baseURL: base, apiKey: "ptr_token")) }

    func data(_ name: String) throws -> Data { try fixture(name, in: .module) }

    func query(_ request: URLRequest?) -> [String: [String]] {
        let items = request?.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? []
        return Dictionary(grouping: items, by: \.name).mapValues { $0.compactMap(\.value) }
    }

    @Test func listsOnlyDockerEnvironmentsWithTheToken() async throws {
        StubURLProtocol.route(host: host, ["GET /portainer/api/endpoints": .json(try data("endpoints"))])
        let environments = try await client.environments()
        #expect(environments.map(\.id) == [1, 3, 4])
        #expect(environments.map(\.status) == [.up, .down, .up])
        #expect(environments.map(\.host) == [nil, "192.168.50.50", "lab.local"])
        let request = StubURLProtocol.requests(for: host).last
        #expect(request?.value(forHTTPHeaderField: "X-API-Key") == "ptr_token")
        #expect(query(request)["types"] == ["1", "2"])
    }

    @Test func containersAllWithStackHealthAndPorts() async throws {
        StubURLProtocol.route(host: host, ["GET /portainer/api/endpoints/1/docker/containers/json": .json(try data("containers"))])
        let containers = try await client.containers(env: 1)
        #expect(query(StubURLProtocol.requests(for: host).last)["all"] == ["1"])
        #expect(containers.count == 6)
        let sonarr = try #require(containers.first)
        #expect(sonarr.name == "sonarr")
        #expect(sonarr.stack == "media")
        #expect(sonarr.health == .healthy)
        #expect(sonarr.ports == [PortMapping(privatePort: 8989, publicPort: 8989)])
        #expect(containers[1].health == .unhealthy)
        #expect(containers[2].failed)
        #expect(containers[2].exitCode == 1)
        #expect(!containers[4].failed)
        #expect(containers[5].state == .unknown)
    }

    @Test func actionsPostToDockerPaths() async throws {
        let paths: [ContainerAction: String] = [
            .start: "start", .stop: "stop", .restart: "restart", .kill: "kill", .pause: "pause", .resume: "unpause",
        ]
        for (action, path) in paths {
            StubURLProtocol.route(host: host, ["POST /portainer/api/endpoints/2/docker/containers/abc/\(path)": .response(status: 204, body: Data())])
            try await client.perform(action, env: 2, id: "abc")
        }
    }

    @Test func alreadyInThatStateIsNotAnError() async throws {
        StubURLProtocol.route(host: host, ["POST /portainer/api/endpoints/2/docker/containers/abc/stop": .response(status: 304, body: Data())])
        try await client.perform(.stop, env: 2, id: "abc")
    }

    @Test func recreateSendsPullImage() async throws {
        StubURLProtocol.route(host: host, ["POST /portainer/api/docker/3/containers/abc/recreate": .json(try data("recreate"))])
        let newID = try await client.recreate(env: 3, id: "abc", pullImage: true)
        #expect(newID == "new123")
        let body = try #require(StubURLProtocol.lastBody(host: host, "POST /portainer/api/docker/3/containers/abc/recreate"))
        #expect(try JSONDecoder().decode([String: Bool].self, from: body) == ["PullImage": true])
    }

    @Test func renameAndRemoveQueries() async throws {
        StubURLProtocol.route(host: host, [
            "POST /portainer/api/endpoints/1/docker/containers/abc/rename": .response(status: 204, body: Data()),
            "DELETE /portainer/api/endpoints/1/docker/containers/abc": .response(status: 204, body: Data()),
        ])
        try await client.rename(env: 1, id: "abc", to: "sonarr-new")
        #expect(query(StubURLProtocol.requests(for: host).last)["name"] == ["sonarr-new"])
        try await client.remove(env: 1, id: "abc", volumes: true)
        let removed = query(StubURLProtocol.requests(for: host).last)
        #expect(removed["v"] == ["1"])
        #expect(removed["force"] == ["1"])
    }

    @Test func logsQueryAndLines() async throws {
        let body = Data("2026-12-13T10:00:05.000000001Z hello\n".utf8)
        StubURLProtocol.route(host: host, ["GET /portainer/api/endpoints/1/docker/containers/abc/logs": .response(status: 200, body: body)])
        let lines = try await client.logs(env: 1, id: "abc", tail: .last(500), since: "2026-12-13T10:00:04.5Z")
        #expect(lines == [LogLine(time: "2026-12-13T10:00:05.000000001Z", text: "hello")])
        let sent = query(StubURLProtocol.requests(for: host).last)
        #expect(sent["tail"] == ["500"])
        #expect(sent["timestamps"] == ["1"])
        #expect(sent["stdout"] == ["1"])
        #expect(sent["stderr"] == ["1"])
        #expect(sent["since"]?.first?.hasSuffix(".500000000") == true)
    }

    @Test func inspectKeepsEnvironmentOrder() async throws {
        StubURLProtocol.route(host: host, ["GET /portainer/api/endpoints/1/docker/containers/a1/json": .json(try data("inspect"))])
        let details = try await client.inspect(env: 1, id: "a1")
        #expect(details.environment.map(\.name) == ["PUID", "TZ", "EMPTY", "URL"])
        #expect(details.environment.last?.value == "http://x?a=b")
        #expect(details.restartPolicy == "unless-stopped")
        #expect(details.health == .healthy)
        #expect(details.finishedAt == nil)
        #expect(details.startedAt != nil)
        #expect(details.stack == "media")
        #expect(details.mounts.map(\.source) == ["/srv/sonarr", "media"])
        #expect(details.mounts.last?.readOnly == true)
        #expect(details.networks.first?.ipAddress == "172.18.0.5")
        #expect(details.ports == [PortMapping(privatePort: 8989, publicPort: 8989), PortMapping(privatePort: 9898, publicPort: nil)])
    }

    @Test func statsAndVersion() async throws {
        StubURLProtocol.route(host: host, [
            "GET /portainer/api/endpoints/1/docker/containers/a1/stats": .json(try data("stats")),
            "GET /portainer/api/system/status": .json(try data("status")),
            "GET /portainer/api/endpoints/1/docker/info": .json(try data("info")),
        ])
        let stats = try await client.stats(env: 1, id: "a1")
        #expect(stats.cpuPercent == 40)
        #expect(try await client.version() == "2.27.3")
        #expect(try await client.dockerInfoName(env: 1) == "mediaserver")
    }
}
