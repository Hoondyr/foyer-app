import Foundation
import Testing
@testable import Core

/// Screens key their loading on `revision`, so a changed API key must change it even
/// when the instance value itself is identical.
@MainActor
@Suite struct InstanceStoreRevisionTests {
    let store = InstanceStore(defaults: UserDefaults(suiteName: "test.\(UUID().uuidString)")!, secrets: InMemorySecretStore())
    let instance = ServiceInstance(id: UUID(), kindID: "sonarr", name: "S", baseURL: URL(string: "http://nas.local:8989/")!, isEnabled: true)

    @Test func changesOnAddKeyOnlyUpdateAndRemove() throws {
        let start = store.revision
        try store.add(instance, apiKey: "a")
        let added = store.revision
        #expect(added != start)
        try store.update(instance, apiKey: "b")
        let updated = store.revision
        #expect(updated != added)
        try store.remove(id: instance.id)
        #expect(store.revision != updated)
    }
}
