import Core
import Foundation

public enum SSHKeyKind: String, Codable, Hashable, Sendable {
    case ed25519, rsa

    public var displayName: String {
        switch self {
        case .ed25519: "Ed25519"
        case .rsa: "RSA"
        }
    }
}

/// A saved SSH key. The private key and its passphrase live only in the Keychain.
public struct SSHKeyRecord: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public let kind: SSHKeyKind
    /// The OpenSSH public key line, such as `ssh-ed25519 AAAA… foyer`.
    public let publicKey: String
    public let created: Date

    public init(id: UUID = UUID(), name: String, kind: SSHKeyKind, publicKey: String, created: Date = .now) {
        self.id = id
        self.name = name
        self.kind = kind
        self.publicKey = publicKey
        self.created = created
    }
}

/// A key's private half, as read from the Keychain.
public struct SSHPrivateKey: Hashable, Sendable {
    /// OpenSSH PEM text (`-----BEGIN OPENSSH PRIVATE KEY-----` …).
    public let pem: String
    public let passphrase: String?

    public init(pem: String, passphrase: String?) {
        self.pem = pem
        self.passphrase = passphrase
    }
}

/// The shared list of SSH keys: records in UserDefaults (`ssh.keys`), secrets in the Keychain
/// (`ssh.key.<id>`, `ssh.passphrase.<id>`).
public struct SSHKeyStore {
    static let listKey = "ssh.keys"
    let defaults: UserDefaults
    let secrets: any SecretStore

    public init(defaults: UserDefaults = .standard, secrets: any SecretStore) {
        self.defaults = defaults
        self.secrets = secrets
    }

    static func keyAccount(_ id: UUID) -> String { "ssh.key.\(id.uuidString)" }
    static func passphraseAccount(_ id: UUID) -> String { "ssh.passphrase.\(id.uuidString)" }

    public func keys() -> [SSHKeyRecord] {
        guard let data = defaults.data(forKey: Self.listKey) else { return [] }
        return (try? JSONDecoder().decode([SSHKeyRecord].self, from: data)) ?? []
    }

    /// Saves the secrets first, so a listed key always has its private half.
    public func add(_ record: SSHKeyRecord, privateKey: String, passphrase: String?) throws {
        try secrets.setSecret(privateKey, for: Self.keyAccount(record.id))
        if let passphrase, !passphrase.isEmpty {
            try secrets.setSecret(passphrase, for: Self.passphraseAccount(record.id))
        } else {
            try secrets.removeSecret(for: Self.passphraseAccount(record.id))
        }
        try save(keys().filter { $0.id != record.id } + [record])
    }

    public func rename(_ id: UUID, to name: String) throws {
        try save(keys().map { var key = $0; if key.id == id { key.name = name }; return key })
    }

    public func remove(_ id: UUID) throws {
        try save(keys().filter { $0.id != id })
        try secrets.removeSecret(for: Self.keyAccount(id))
        try secrets.removeSecret(for: Self.passphraseAccount(id))
    }

    public func privateKey(for id: UUID) -> SSHPrivateKey? {
        guard let pem = try? secrets.secret(for: Self.keyAccount(id)) else { return nil }
        return SSHPrivateKey(pem: pem, passphrase: try? secrets.secret(for: Self.passphraseAccount(id)))
    }

    private func save(_ records: [SSHKeyRecord]) throws {
        defaults.set(try JSONEncoder().encode(records), forKey: Self.listKey)
    }
}
