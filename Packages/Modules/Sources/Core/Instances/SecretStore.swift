import Foundation

/// Stores API keys. The app uses the Keychain; tests use `InMemorySecretStore`.
public protocol SecretStore: Sendable {
    func secret(for account: String) throws -> String?
    func setSecret(_ value: String, for account: String) throws
    func removeSecret(for account: String) throws
}

public final class InMemorySecretStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: String] = [:]

    public init() {}

    public func secret(for account: String) throws -> String? {
        lock.withLock { values[account] }
    }

    public func setSecret(_ value: String, for account: String) throws {
        lock.withLock { values[account] = value }
    }

    public func removeSecret(for account: String) throws {
        _ = lock.withLock { values.removeValue(forKey: account) }
    }
}
