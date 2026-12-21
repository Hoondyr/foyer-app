import Core
import Foundation
import Testing
import TestSupport
@testable import PortainerCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@Suite struct StackClientTests {
    let host = uniqueHost()
    let http = HTTPClient(session: StubURLProtocol.session())
    var base: URL { URL(string: "https://\(host)/portainer/")! }
    var client: PortainerClient { PortainerClient(http: http, connection: Connection(baseURL: base, apiKey: "ptr_token")) }

    func data(_ name: String) throws -> Data { try fixture(name, in: .module) }

    func query(_ request: URLRequest?) -> [String: [String]] {
        let items = request?.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? []
        return Dictionary(grouping: items, by: \.name).mapValues { $0.compactMap(\.value) }
    }

    func json(_ body: Data?) throws -> [String: Any] {
        let data = try #require(body)
        let object = try JSONSerialization.jsonObject(with: data)
        return try #require(object as? [String: Any])
    }

    @Test func stacksDecode() async throws {
        StubURLProtocol.route(host: host, ["GET /portainer/api/stacks": .json(try data("stacks"))])
        let stacks = try await client.stacks(env: 3)
        #expect(stacks.map(\.name) == ["media", "tools", "bare"])
        let media = stacks[0]
        #expect(media.id == 2)
        #expect(media.type == .compose)
        #expect(media.status == .active)
        #expect(media.variables == [StackVariable(name: "TZ", value: "Europe/Amsterdam"), StackVariable(name: "PUID", value: "1000")])
        #expect(media.prune)
        #expect(media.git == nil)
        #expect(media.created == Date(timeIntervalSince1970: 1_765_000_000))
        #expect(media.updated == Date(timeIntervalSince1970: 1_765_600_000))
        let tools = stacks[1]
        #expect(tools.status == .inactive)
        #expect(tools.git == StackGit(url: "https://github.com/me/tools.git", reference: "refs/heads/main", path: "docker-compose.yml", username: "me"))
        #expect(tools.isGit)
        #expect(tools.updated == nil)
    }

    @Test func stackWithNullsDecodes() async throws {
        StubURLProtocol.route(host: host, ["GET /portainer/api/stacks": .json(try data("stacks"))])
        let bare = try #require(try await client.stacks(env: 3).first { $0.name == "bare" })
        #expect(bare.variables.isEmpty)
        #expect(bare.git == nil)
        #expect(!bare.prune)
        #expect(bare.updated == nil)
    }

    @Test func malformedEnvIsMarkedUnreadable() throws {
        let json = Data(#"{"Id":4,"Name":"odd","EndpointId":3,"Env":{"TZ":"UTC"}}"#.utf8)
        let stack = try JSONDecoder().decode(PortainerStack.self, from: json)
        #expect(stack.variables.isEmpty)
        #expect(stack.variablesUnreadable)
    }

    @Test func nullOrMissingEnvIsReadable() throws {
        for json in [#"{"Id":4,"Name":"a","Env":null}"#, #"{"Id":4,"Name":"a"}"#] {
            let stack = try JSONDecoder().decode(PortainerStack.self, from: Data(json.utf8))
            #expect(!stack.variablesUnreadable)
        }
    }

    @Test func stacksAreFilteredByEnvironment() async throws {
        StubURLProtocol.route(host: host, ["GET /portainer/api/stacks": .json(try data("stacks"))])
        let stacks = try await client.stacks(env: 3)
        #expect(!stacks.contains { $0.name == "elsewhere" })
        #expect(query(StubURLProtocol.requests(for: host).last)["filters"] == ["{\"EndpointID\":3}"])
    }

    @Test func stackFileReadsContent() async throws {
        StubURLProtocol.route(host: host, ["GET /portainer/api/stacks/2/file": .json(try data("stack-file"))])
        #expect(try await client.stackFile(id: 2) == "services:\n  web:\n    image: nginx\n")
    }

    @Test func startStopAndDeleteSendEndpointID() async throws {
        StubURLProtocol.route(host: host, [
            "POST /portainer/api/stacks/2/start": .json(try data("stack")),
            "POST /portainer/api/stacks/2/stop": .json(try data("stack")),
            "DELETE /portainer/api/stacks/2": .response(status: 204, body: Data()),
        ])
        try await client.startStack(id: 2, env: 3)
        #expect(query(StubURLProtocol.requests(for: host).last)["endpointId"] == ["3"])
        try await client.stopStack(id: 2, env: 3)
        #expect(query(StubURLProtocol.requests(for: host).last)["endpointId"] == ["3"])
        try await client.deleteStack(id: 2, env: 3)
        let last = query(StubURLProtocol.requests(for: host).last)
        #expect(last["endpointId"] == ["3"])
        #expect(last["external"] == ["false"])
        #expect(StubURLProtocol.requests(for: host).count == 3)
    }

    @Test func updateSendsFileVariablesAndBothPullFlags() async throws {
        StubURLProtocol.route(host: host, ["PUT /portainer/api/stacks/2": .json(try data("stack"))])
        try await client.updateStack(id: 2, env: 3, file: "services: {}\n", variables: [StackVariable(name: "TZ", value: "UTC")],
                                     options: StackDeployOptions(repull: true, prune: false))
        #expect(query(StubURLProtocol.requests(for: host).last)["endpointId"] == ["3"])
        let body = try json(StubURLProtocol.lastBody(host: host, "PUT /portainer/api/stacks/2"))
        #expect(body["StackFileContent"] as? String == "services: {}\n")
        #expect(body["Env"] as? [[String: String]] == [["name": "TZ", "value": "UTC"]])
        #expect(body["Prune"] as? Bool == false)
        #expect(body["RepullImageAndRedeploy"] as? Bool == true)
        #expect(body["PullImage"] as? Bool == true)
    }

    @Test func gitRedeploySendsReference() async throws {
        StubURLProtocol.route(host: host, ["PUT /portainer/api/stacks/5/git/redeploy": .json(try data("stack"))])
        try await client.gitRedeploy(id: 5, env: 3, git: StackGit(url: "u", reference: "refs/heads/main", path: "p"), variables: [],
                                     options: StackDeployOptions(repull: false, prune: true))
        #expect(query(StubURLProtocol.requests(for: host).last)["endpointId"] == ["3"])
        let body = try json(StubURLProtocol.lastBody(host: host, "PUT /portainer/api/stacks/5/git/redeploy"))
        #expect(body["RepositoryReferenceName"] as? String == "refs/heads/main")
        #expect(body["Prune"] as? Bool == true)
        #expect(body["RepullImageAndRedeploy"] as? Bool == false)
        #expect(body["PullImage"] as? Bool == false)
        #expect(body["RepositoryAuthentication"] as? Bool == false)
    }

    /// Portainer 2.27 uses the saved password only when asked to and given the user name.
    @Test func gitRedeployKeepsSavedCredentials() async throws {
        StubURLProtocol.route(host: host, ["PUT /portainer/api/stacks/5/git/redeploy": .json(try data("stack"))])
        try await client.gitRedeploy(id: 5, env: 3, git: StackGit(url: "u", reference: "refs/heads/main", path: "p", username: "me"),
                                     variables: [], options: StackDeployOptions())
        let body = try json(StubURLProtocol.lastBody(host: host, "PUT /portainer/api/stacks/5/git/redeploy"))
        #expect(body["RepositoryAuthentication"] as? Bool == true)
        #expect(body["RepositoryUsername"] as? String == "me")
        #expect(body["RepositoryPassword"] as? String == "")
    }

    @Test func createSendsNameFileAndVariables() async throws {
        StubURLProtocol.route(host: host, ["POST /portainer/api/stacks/create/standalone/string": .json(try data("stack"))])
        let stack = try await client.createStack(env: 3, name: "new-stack", file: "services: {}\n", variables: [StackVariable(name: "A", value: "1")])
        #expect(stack.id == 12)
        #expect(stack.name == "new-stack")
        #expect(query(StubURLProtocol.requests(for: host).last)["endpointId"] == ["3"])
        let body = try json(StubURLProtocol.lastBody(host: host, "POST /portainer/api/stacks/create/standalone/string"))
        #expect(body["Name"] as? String == "new-stack")
        #expect(body["StackFileContent"] as? String == "services: {}\n")
        #expect(body["Env"] as? [[String: String]] == [["name": "A", "value": "1"]])
    }
}
