import Foundation
import Testing
@testable import Core

@MainActor
@Suite struct InstanceStoreTests {
    let defaults = UserDefaults(suiteName: "test.\(UUID().uuidString)")!
    let secrets = InMemorySecretStore()

    func makeStore() -> InstanceStore { InstanceStore(defaults: defaults, secrets: secrets) }

    func sonarr(_ name: String = "Sonarr") -> ServiceInstance {
        ServiceInstance(id: UUID(), kindID: "sonarr", name: name, baseURL: URL(string: "http://nas.local:8989/")!, isEnabled: true)
    }

    @Test func addPersistsAndStoresKeySeparately() throws {
        let instance = sonarr()
        try makeStore().add(instance, apiKey: "secret-key-123")

        let reloaded = makeStore()
        #expect(reloaded.instances == [instance])
        #expect(try reloaded.apiKey(for: instance.id) == "secret-key-123")

        let raw = try #require(defaults.data(forKey: "instances.v1"))
        #expect(!String(decoding: raw, as: UTF8.self).contains("secret-key-123"))
    }

    /// One entry this version can't read (saved by another version) must not cost the others.
    @Test func unreadableEntryKeepsTheRestAndSurvivesSaving() throws {
        let good = sonarr("Good")
        let entry = String(decoding: try JSONEncoder().encode(good), as: UTF8.self)
        defaults.set(Data("[{\"id\":\"odd\",\"kindID\":7},\(entry)]".utf8), forKey: "instances.v1")

        let store = makeStore()
        #expect(store.instances == [good])

        let added = sonarr("Added")
        try store.add(added, apiKey: "a")
        #expect(makeStore().instances == [good, added])
        let raw = String(decoding: try #require(defaults.data(forKey: "instances.v1")), as: UTF8.self)
        #expect(raw.contains("\"odd\""))
    }

    @Test func unreadableDataIsKeptAsideBeforeSaving() throws {
        defaults.set(Data("not json".utf8), forKey: "instances.v1")
        let store = makeStore()
        #expect(store.instances.isEmpty)
        try store.add(sonarr(), apiKey: "a")
        #expect(makeStore().instances.count == 1)
        #expect(defaults.data(forKey: "instances.v1.unreadable") == Data("not json".utf8))
    }

    @Test func supportsMultipleInstancesOfSameKind() throws {
        let store = makeStore()
        try store.add(sonarr("4K"), apiKey: "a")
        try store.add(sonarr("HD"), apiKey: "b")
        #expect(store.instances(ofKind: "sonarr").count == 2)
        #expect(store.instances(ofKind: "radarr").isEmpty)
    }

    @Test func updateWithNilKeepsExistingKey() throws {
        let store = makeStore()
        var instance = sonarr()
        try store.add(instance, apiKey: "a")
        instance.name = "Renamed"
        try store.update(instance, apiKey: nil)
        #expect(store.instances.first?.name == "Renamed")
        #expect(try store.apiKey(for: instance.id) == "a")
    }

    @Test func updateWithKeyReplacesIt() throws {
        let store = makeStore()
        let instance = sonarr()
        try store.add(instance, apiKey: "a")
        try store.update(instance, apiKey: "b")
        #expect(try store.apiKey(for: instance.id) == "b")
    }

    @Test func removeDeletesSecret() throws {
        let store = makeStore()
        let instance = sonarr()
        try store.add(instance, apiKey: "a")
        try store.remove(id: instance.id)
        #expect(store.instances.isEmpty)
        #expect(try secrets.secret(for: instance.id.uuidString) == nil)
        #expect(makeStore().instances.isEmpty)
    }

    @Test func corruptDefaultsYieldsEmptyStore() {
        defaults.set(Data("x".utf8), forKey: "instances.v1")
        #expect(makeStore().instances.isEmpty)
    }

    @Test func decodesInstanceSavedBeforeFallback() throws {
        let json = #"{"id":"6F1C2B9A-0000-4000-8000-000000000001","kindID":"sonarr","name":"S","baseURL":"http://a","isEnabled":true}"#
        let instance = try JSONDecoder().decode(ServiceInstance.self, from: Data(json.utf8))
        #expect(instance.fallbackURL == nil)
        #expect(instance.baseURL == URL(string: "http://a"))
    }

    @Test func instanceWithoutLinksDecodes() throws {
        let json = #"{"id":"6F1C2B9A-0000-4000-8000-000000000001","kindID":"bazarr","name":"B","baseURL":"http://a","isEnabled":true}"#
        let instance = try JSONDecoder().decode(ServiceInstance.self, from: Data(json.utf8))
        #expect(instance.links == nil)
    }

    @Test func instanceLinksRoundTrip() throws {
        let sonarrID = UUID()
        let instance = ServiceInstance(kindID: "bazarr", name: "B", baseURL: URL(string: "http://a")!, links: ["sonarr": sonarrID])
        let store = makeStore()
        try store.add(instance, apiKey: "k")
        #expect(makeStore().instances.first?.links == ["sonarr": sonarrID])
    }

    @Test func fallbackRoundTrips() throws {
        var instance = sonarr()
        instance.fallbackURL = URL(string: "https://sonarr.example.com/")
        let store = makeStore()
        try store.add(instance, apiKey: "k")
        #expect(makeStore().instances.first?.fallbackURL == URL(string: "https://sonarr.example.com/"))
    }
}

@Suite struct StaticConnectionProviderTests {
    @Test func usesBaseURLAndStoredKey() async throws {
        let secrets = InMemorySecretStore()
        let instance = ServiceInstance(id: UUID(), kindID: "radarr", name: "Radarr", baseURL: URL(string: "https://h/radarr/")!, isEnabled: true)
        try secrets.setSecret("k", for: instance.id.uuidString)
        let connection = try await StaticConnectionProvider(secrets: secrets).connection(for: instance)
        #expect(connection == Connection(baseURL: URL(string: "https://h/radarr/")!, apiKey: "k"))
    }

    @Test func missingKeyThrows() async {
        let instance = ServiceInstance(id: UUID(), kindID: "radarr", name: "Radarr", baseURL: URL(string: "https://h/")!, isEnabled: true)
        await #expect(throws: APIError.missingAPIKey) {
            try await StaticConnectionProvider(secrets: InMemorySecretStore()).connection(for: instance)
        }
    }
}

@Suite struct LoadableTests {
    @Test func valueIncludesPrevious() {
        #expect(Loadable<Int>.idle.value == nil)
        #expect(Loadable<Int>.loading(previous: 1).value == 1)
        #expect(Loadable<Int>.loaded(2).value == 2)
        #expect(Loadable<Int>.failed(.timedOut, previous: 3).value == 3)
    }
}
