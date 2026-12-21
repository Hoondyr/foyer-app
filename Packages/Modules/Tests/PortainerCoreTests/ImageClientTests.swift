import Core
import Foundation
import Testing
import TestSupport
@testable import PortainerCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@Suite struct ImageClientTests {
    let host = uniqueHost()
    let http = HTTPClient(session: StubURLProtocol.session())
    var base: URL { URL(string: "https://\(host)/portainer/")! }
    var client: PortainerClient { PortainerClient(http: http, connection: Connection(baseURL: base, apiKey: "ptr_token")) }
    let docker = "/portainer/api/endpoints/3/docker"

    func data(_ name: String) throws -> Data { try fixture(name, in: .module) }

    func query(_ request: URLRequest?) -> [String: [String]] {
        let items = request?.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? []
        return Dictionary(grouping: items, by: \.name).mapValues { $0.compactMap(\.value) }
    }

    @Test func imagesDecode() async throws {
        StubURLProtocol.route(host: host, ["GET \(docker)/images/json": .json(try data("images"))])
        let images = try await client.images(env: 3)
        #expect(images.map(\.tags) == [["lscr.io/linuxserver/sonarr:latest"], [], []])
        #expect(images.map(\.digests) == [["sha256:aaa111"], [], ["sha256:ccc333"]])
        #expect(images[0].size == 250_000_000)
        #expect(images[0].created == Date(timeIntervalSince1970: 1_733_000_000))
        #expect(images[0].shortID == "img1aaaaaaaa")
    }

    @Test func containersHaveImageVolumesAndNetworks() async throws {
        StubURLProtocol.route(host: host, ["GET \(docker)/containers/json": .json(try data("containers"))])
        let sonarr = try #require(try await client.containers(env: 3).first)
        #expect(sonarr.imageID == "sha256:img1")
        #expect(sonarr.volumes == ["sonarr_config"])
        #expect(sonarr.networks == ["media_default", "proxy"])
    }

    @Test func pullSendsNameAndTag() async throws {
        StubURLProtocol.route(host: host, ["POST \(docker)/images/create": .json(try data("pull-ok"))])
        try await client.pullImage(env: 3, reference: "ghcr.io/a/b:1.2")
        let q = query(StubURLProtocol.requests(for: host).last)
        #expect(q["fromImage"] == ["ghcr.io/a/b"])
        #expect(q["tag"] == ["1.2"])
    }

    @Test func pullByDigestSendsTheDigest() async throws {
        StubURLProtocol.route(host: host, ["POST \(docker)/images/create": .json(try data("pull-ok"))])
        try await client.pullImage(env: 3, reference: "x/y@sha256:abc")
        let q = query(StubURLProtocol.requests(for: host).last)
        #expect(q["fromImage"] == ["x/y"])
        #expect(q["tag"] == ["sha256:abc"])
    }

    @Test func pullStreamErrorThrows() async throws {
        StubURLProtocol.route(host: host, ["POST \(docker)/images/create": .json(try data("pull-error"))])
        await #expect(throws: APIError.server(status: 200, message: "manifest unknown")) {
            try await client.pullImage(env: 3, reference: "x/y")
        }
    }

    @Test func removeImageDoesNotForce() async throws {
        StubURLProtocol.route(host: host, ["DELETE \(docker)/images/sha256:img1": .json(Data("[]".utf8))])
        try await client.removeImage(env: 3, id: "sha256:img1")
        #expect(StubURLProtocol.requests(for: host).count == 1)
        #expect(query(StubURLProtocol.requests(for: host).last)["force"] == nil)
    }

    @Test func pruneImagesRemovesAllUnused() async throws {
        StubURLProtocol.route(host: host, ["POST \(docker)/images/prune": .json(try data("prune-images"))])
        let result = try await client.pruneImages(env: 3)
        #expect(result == PruneResult(count: 2, reclaimed: 12345))
        #expect(query(StubURLProtocol.requests(for: host).last)["filters"] == ["{\"dangling\":[\"false\"]}"])
    }

    @Test func volumesDecode() async throws {
        StubURLProtocol.route(host: host, ["GET \(docker)/volumes": .json(try data("volumes"))])
        let volumes = try await client.volumes(env: 3)
        #expect(volumes.map(\.name) == ["sonarr_config", "orphan"])
        #expect(volumes[0].driver == "local")
        #expect(volumes[0].created != nil)
    }

    @Test func pruneVolumesIncludesNamed() async throws {
        StubURLProtocol.route(host: host, ["POST \(docker)/volumes/prune": .json(try data("prune-volumes"))])
        let result = try await client.pruneVolumes(env: 3)
        #expect(result == PruneResult(count: 1, reclaimed: 99))
        #expect(query(StubURLProtocol.requests(for: host).last)["filters"] == ["{\"all\":[\"true\"]}"])
    }

    @Test func networksDecode() async throws {
        StubURLProtocol.route(host: host, ["GET \(docker)/networks": .json(try data("networks"))])
        let networks = try await client.networks(env: 3)
        #expect(networks.map(\.name) == ["bridge", "media_default", "host"])
        #expect(networks[0].subnets == ["172.17.0.0/16"])
        #expect(networks.map(\.isBuiltIn) == [true, false, true])
    }

    @Test func imagesDiskUsageReadsLayersSize() async throws {
        StubURLProtocol.route(host: host, ["GET \(docker)/system/df": .json(Data(#"{"LayersSize":12400000000,"Images":[{"Id":"x"}]}"#.utf8))])
        #expect(try await client.imagesDiskUsage(env: 3) == 12_400_000_000)
        #expect(query(StubURLProtocol.requests(for: host).last)["type"] == ["image"])
    }

    @Test func digestSendsRegistryAuth() async throws {
        StubURLProtocol.route(host: host, ["GET \(docker)/distribution/ghcr.io/me/private:latest/json": .json(try data("distribution"))])
        _ = try await client.registryDigest(env: 3, reference: "ghcr.io/me/private:latest", auth: "eyJ1c2VybmFtZSI6Im1lIn0=")
        #expect(StubURLProtocol.requests(for: host).last?.value(forHTTPHeaderField: "X-Registry-Auth") == "eyJ1c2VybmFtZSI6Im1lIn0=")
    }

    @Test func digestWithoutSignInSendsNoAuth() async throws {
        StubURLProtocol.route(host: host, ["GET \(docker)/distribution/ghcr.io/a/b:latest/json": .json(try data("distribution"))])
        _ = try await client.registryDigest(env: 3, reference: "ghcr.io/a/b:latest", auth: nil)
        #expect(StubURLProtocol.requests(for: host).last?.value(forHTTPHeaderField: "X-Registry-Auth") == nil)
    }

    @Test func registryDigestReadsDescriptor() async throws {
        StubURLProtocol.route(host: host, ["GET \(docker)/distribution/ghcr.io/a/b:latest/json": .json(try data("distribution"))])
        #expect(try await client.registryDigest(env: 3, reference: "ghcr.io/a/b:latest") == "sha256:new999")
    }

    @Test func imageReferenceSplits() {
        #expect(ImageReference.split("nginx") == ("nginx", "latest"))
        #expect(ImageReference.split("ghcr.io/a/b:1.2") == ("ghcr.io/a/b", "1.2"))
        #expect(ImageReference.split("host:5000/x") == ("host:5000/x", "latest"))
        #expect(ImageReference.split("host:5000/x:2") == ("host:5000/x", "2"))
        #expect(ImageReference.split("x@sha256:abc") == ("x", ""))
    }
}
