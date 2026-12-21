import Foundation
import Observation

/// The list of configured servers. Instance details go to `UserDefaults` (injectable so a
/// widget can later share an App Group suite); API keys go to the `SecretStore`.
@MainActor
@Observable
public final class InstanceStore {
    public private(set) var instances: [ServiceInstance]
    /// Bumps on every change, including a new API key, so screens can reload on it.
    public private(set) var revision = 0

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let secrets: any SecretStore
    @ObservationIgnored private let key: String

    public init(defaults: UserDefaults, secrets: any SecretStore, key: String = "instances.v1") {
        self.defaults = defaults
        self.secrets = secrets
        self.key = key
        if let data = defaults.data(forKey: key),
           let saved = try? JSONDecoder().decode([ServiceInstance].self, from: data) {
            instances = saved
        } else {
            instances = []
        }
    }

    public func instances(ofKind kindID: String) -> [ServiceInstance] {
        instances.filter { $0.kindID == kindID }
    }

    public func add(_ instance: ServiceInstance, apiKey: String) throws {
        try secrets.setSecret(apiKey, for: instance.id.uuidString)
        instances.append(instance)
        try persist()
    }

    /// Updates an instance. A `nil` key keeps the stored one.
    public func update(_ instance: ServiceInstance, apiKey: String?) throws {
        guard let index = instances.firstIndex(where: { $0.id == instance.id }) else { return }
        if let apiKey {
            try secrets.setSecret(apiKey, for: instance.id.uuidString)
        }
        instances[index] = instance
        try persist()
    }

    public func remove(id: UUID) throws {
        try secrets.removeSecret(for: id.uuidString)
        instances.removeAll { $0.id == id }
        try persist()
    }

    public func apiKey(for id: UUID) throws -> String? {
        try secrets.secret(for: id.uuidString)
    }

    private func persist() throws {
        revision += 1
        defaults.set(try JSONEncoder().encode(instances), forKey: key)
    }
}
