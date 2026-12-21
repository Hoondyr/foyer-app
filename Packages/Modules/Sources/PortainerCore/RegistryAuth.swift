import Core
import Foundation

/// A sign-in for a private registry, used only to check for image updates. Portainer's own
/// saved registries can't be used: its proxy fills them in for pulls only and never returns
/// their passwords.
public struct RegistryCredential: Codable, Hashable, Sendable, Identifiable {
    /// The registry's host, such as "ghcr.io"; "docker.io" for Docker Hub.
    public let host: String
    public let username: String
    public let token: String

    public var id: String { "\(host) \(username)" }

    public init(host: String, username: String, token: String) {
        var cleaned = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for scheme in ["https://", "http://"] where cleaned.hasPrefix(scheme) { cleaned.removeFirst(scheme.count) }
        // The host only: "ghcr.io/myorg" signs in to ghcr.io.
        if let slash = cleaned.firstIndex(of: "/") { cleaned = String(cleaned[..<slash]) }
        if ["index.docker.io", "registry-1.docker.io", "hub.docker.com"].contains(cleaned) { cleaned = "docker.io" }
        self.host = cleaned
        self.username = username.trimmingCharacters(in: .whitespacesAndNewlines)
        self.token = token.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public enum RegistryAuth {
    /// The registry host an image reference lives on: its first part when that looks like a
    /// host (has a dot or a port, or is "localhost"), otherwise Docker Hub.
    public static func host(of reference: String) -> String {
        let name = ImageReference.split(reference).name
        let parts = name.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2, let first = parts.first, first.contains(".") || first.contains(":") || first == "localhost" else { return "docker.io" }
        let lowered = first.lowercased()
        return ["index.docker.io", "registry-1.docker.io"].contains(lowered) ? "docker.io" : lowered
    }

    /// Docker's `X-Registry-Auth` for the sign-in matching the reference's registry, or nil.
    public static func header(for reference: String, credentials: [RegistryCredential]) -> String? {
        let host = host(of: reference)
        guard let credential = credentials.first(where: { $0.host == host }) else { return nil }
        let fields = ["username": credential.username, "password": credential.token, "serveraddress": credential.host]
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let data = try? encoder.encode(fields) else { return nil }
        return data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
    }
}

/// Registry sign-ins for one Portainer server, kept as JSON in the Keychain.
public struct RegistryCredentialStore: Sendable {
    let secrets: any SecretStore
    let server: UUID

    public init(secrets: any SecretStore, server: UUID) {
        self.secrets = secrets
        self.server = server
    }

    var account: String { "portainer.registries.\(server.uuidString)" }

    public func load() -> [RegistryCredential] {
        guard let json = try? secrets.secret(for: account), let data = json.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([RegistryCredential].self, from: data)) ?? []
    }

    public func save(_ credentials: [RegistryCredential]) throws {
        guard !credentials.isEmpty else {
            try secrets.removeSecret(for: account)
            return
        }
        let data = try JSONEncoder().encode(credentials)
        try secrets.setSecret(String(decoding: data, as: UTF8.self), for: account)
    }
}
