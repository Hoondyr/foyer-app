import Core
import Foundation
import Testing
@testable import PortainerCore

@Suite struct RegistryAuthTests {
    let credentials = [
        RegistryCredential(host: "ghcr.io", username: "me", token: "ghp_1"),
        RegistryCredential(host: "docker.io", username: "hub", token: "dckr_2"),
    ]

    private func decoded(_ header: String?) throws -> [String: String] {
        let base64 = try #require(header).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let data = try #require(Data(base64Encoded: base64))
        return try JSONDecoder().decode([String: String].self, from: data)
    }

    @Test func matchesHost() throws {
        let fields = try decoded(RegistryAuth.header(for: "ghcr.io/me/private:latest", credentials: credentials))
        #expect(fields == ["username": "me", "password": "ghp_1", "serveraddress": "ghcr.io"])
    }

    @Test func dockerHubWhenNoHost() throws {
        #expect(try decoded(RegistryAuth.header(for: "me/app:1", credentials: credentials))["username"] == "hub")
        #expect(try decoded(RegistryAuth.header(for: "docker.io/me/app:1", credentials: credentials))["username"] == "hub")
    }

    @Test func noMatchIsNil() {
        #expect(RegistryAuth.header(for: "lscr.io/linuxserver/sonarr:latest", credentials: credentials) == nil)
        #expect(RegistryAuth.header(for: "ghcr.io/a/b", credentials: []) == nil)
    }

    @Test func hostIsCleanedWhenSaved() {
        #expect(RegistryCredential(host: " https://GHCR.io/ ", username: "me", token: "t").host == "ghcr.io")
        #expect(RegistryCredential(host: "ghcr.io/myorg", username: "me", token: "t").host == "ghcr.io")
    }

    @Test func headerIsBase64URL() throws {
        let header = try #require(RegistryAuth.header(for: "ghcr.io/x", credentials: [RegistryCredential(host: "ghcr.io", username: "a?>", token: "~~~???")]))
        #expect(!header.contains("+") && !header.contains("/"))
    }
}

@Suite struct RegistryCredentialStoreTests {
    @Test func savesAndLoadsPerServer() throws {
        let secrets = InMemorySecretStore()
        let server = UUID()
        let store = RegistryCredentialStore(secrets: secrets, server: server)
        #expect(store.load().isEmpty)
        try store.save([RegistryCredential(host: "ghcr.io", username: "me", token: "t")])
        #expect(store.load() == [RegistryCredential(host: "ghcr.io", username: "me", token: "t")])
        #expect(RegistryCredentialStore(secrets: secrets, server: UUID()).load().isEmpty)
        #expect(try secrets.secret(for: "portainer.registries.\(server.uuidString)") != nil)
    }
}
