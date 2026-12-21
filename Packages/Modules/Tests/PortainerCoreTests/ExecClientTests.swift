import Core
import Foundation
import Testing
import TestSupport
@testable import PortainerCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@Suite struct ExecClientTests {
    let host = uniqueHost()
    let http = HTTPClient(session: StubURLProtocol.session())
    var base: URL { URL(string: "https://\(host)/portainer/")! }
    var client: PortainerClient { PortainerClient(http: http, connection: Connection(baseURL: base, apiKey: "ptr_token")) }
    let docker = "/portainer/api/endpoints/3/docker"

    @Test func createExecSendsTty() async throws {
        StubURLProtocol.route(host: host, ["POST \(docker)/containers/abc/exec": .json(Data(#"{"Id":"exec123"}"#.utf8), status: 201)])
        let id = try await client.createExec(env: 3, id: "abc")
        #expect(id == "exec123")
        let body = try #require(StubURLProtocol.lastBody(host: host, "POST \(docker)/containers/abc/exec"))
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json["Tty"] as? Bool == true)
        #expect(json["AttachStdin"] as? Bool == true)
        #expect(json["AttachStdout"] as? Bool == true)
        #expect(json["AttachStderr"] as? Bool == true)
        #expect(json["Cmd"] as? [String] == ["/bin/sh", "-c", "command -v bash >/dev/null && exec bash || exec sh"])
    }

    @Test func resizeSendsSize() async throws {
        StubURLProtocol.route(host: host, ["POST \(docker)/exec/exec123/resize": .json(Data(), status: 201)])
        try await client.resizeExec(env: 3, exec: "exec123", cols: 80, rows: 24)
        let request = try #require(StubURLProtocol.requests(for: host).last)
        let items = URLComponents(url: try #require(request.url), resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(items.first { $0.name == "h" }?.value == "24")
        #expect(items.first { $0.name == "w" }?.value == "80")
    }

    @Test func consoleAddressIsTheWebSocket() throws {
        let url = try #require(client.execWebSocketURL(env: 3, exec: "exec123"))
        #expect(url.absoluteString == "wss://\(host)/portainer/api/websocket/exec?id=exec123&endpointId=3")
        let plain = PortainerClient(http: http, connection: Connection(baseURL: URL(string: "http://\(host):9000/")!, apiKey: "k"))
        #expect(plain.execWebSocketURL(env: 1, exec: "e")?.absoluteString == "ws://\(host):9000/api/websocket/exec?id=e&endpointId=1")
    }
}
