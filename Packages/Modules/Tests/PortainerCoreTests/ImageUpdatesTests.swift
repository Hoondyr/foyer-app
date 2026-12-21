import Core
import Foundation
import Testing
@testable import PortainerCore

private func container(_ id: String, image: String, imageID: String, labels: [String: String] = [:]) -> DockerContainer {
    DockerContainer(id: id, name: id, image: image, state: .running, labels: labels, imageID: imageID)
}

/// Counts registry questions.
private actor Asked {
    var references: [String] = []
    func add(_ reference: String) { references.append(reference) }
}

@Suite struct ImageUpdatesTests {
    let images = [
        DockerImage(id: "i1", tags: ["ghcr.io/a/b:latest"], digests: ["sha256:old"]),
        DockerImage(id: "i2", tags: ["mine:dev"], digests: []),
        DockerImage(id: "i3", tags: ["nginx:latest"], digests: ["sha256:same"]),
    ]

    @Test func newerDigestIsAnUpdate() async {
        let result = await ImageUpdates.check(containers: [container("c1", image: "ghcr.io/a/b:latest", imageID: "i1")], images: images) { _ in "sha256:new" }
        #expect(result["c1"] == .updateAvailable)
    }

    @Test func sameDigestIsUpToDate() async {
        let result = await ImageUpdates.check(containers: [container("c3", image: "nginx", imageID: "i3")], images: images) { reference in
            reference == "nginx:latest" ? "sha256:same" : "sha256:other"
        }
        #expect(result["c3"] == .upToDate)
    }

    @Test func uncheckableImagesAreNotCalledUpToDate() async {
        let containers = [
            container("local", image: "mine:dev", imageID: "i2"),
            container("byid", image: "sha256:abcdef", imageID: "i1"),
            container("gone", image: "x:1", imageID: "missing"),
        ]
        let result = await ImageUpdates.check(containers: containers, images: images) { _ in "sha256:old" }
        #expect(result["local"] == .builtLocally)
        #expect(result["byid"] == .couldNotCheck)
        #expect(result["gone"] == .couldNotCheck)
    }

    @Test func eachImageIsCheckedOnce() async {
        let asked = Asked()
        let containers = [container("c1", image: "ghcr.io/a/b:latest", imageID: "i1"), container("c2", image: "ghcr.io/a/b:latest", imageID: "i1")]
        let result = await ImageUpdates.check(containers: containers, images: images) { reference in
            await asked.add(reference)
            return "sha256:old"
        }
        #expect(await asked.references == ["ghcr.io/a/b:latest"])
        #expect(result["c1"] == .upToDate)
        #expect(result["c2"] == .upToDate)
    }

    /// After a newer image is pulled for the tag, Docker names the container's image by its id.
    @Test func movedTagIsAnUpdate() async {
        let images = [DockerImage(id: "old", digests: ["sha256:o"]), DockerImage(id: "new", tags: ["nginx:latest"], digests: ["sha256:n"])]
        let asked = Asked()
        let result = await ImageUpdates.check(
            containers: [container("c1", image: "sha256:old", imageID: "old")], images: images, configured: ["c1": "nginx"]
        ) { reference in
            await asked.add(reference)
            return "sha256:n"
        }
        #expect(result["c1"] == .updateAvailable)
        #expect(await asked.references.isEmpty)
    }

    @Test func idNamedContainerIsCheckedByItsConfiguredName() async {
        let images = [DockerImage(id: "i1", digests: ["sha256:old"])]
        let result = await ImageUpdates.check(
            containers: [container("c1", image: "sha256:i1", imageID: "i1")], images: images, configured: ["c1": "ghcr.io/a/b:latest"]
        ) { reference in
            reference == "ghcr.io/a/b:latest" ? "sha256:old" : "sha256:x"
        }
        #expect(result["c1"] == .upToDate)
    }

    @Test func failedCheckIsCouldNotCheck() async {
        let result = await ImageUpdates.check(containers: [container("c1", image: "ghcr.io/a/b:latest", imageID: "i1")], images: images) { _ async throws(APIError) -> String in
            throw .unauthorized
        }
        #expect(result["c1"] == .couldNotCheck)
    }
}

@Suite struct UpdateLinkTests {
    @Test func githubSourceOpensReleases() {
        #expect(UpdateLink.url(image: "ghcr.io/a/b:latest", labels: ["org.opencontainers.image.source": "https://github.com/a/b"])
                == URL(string: "https://github.com/a/b/releases"))
        #expect(UpdateLink.url(image: "x", labels: ["org.opencontainers.image.source": "https://gitlab.com/a/b"])
                == URL(string: "https://gitlab.com/a/b"))
    }

    @Test func dockerHubOfficialAndNamespaced() {
        #expect(UpdateLink.url(image: "nginx:latest", labels: [:]) == URL(string: "https://hub.docker.com/r/_/nginx/tags"))
        #expect(UpdateLink.url(image: "restic/restic", labels: [:]) == URL(string: "https://hub.docker.com/r/restic/restic/tags"))
        #expect(UpdateLink.url(image: "docker.io/library/redis:7", labels: [:]) == URL(string: "https://hub.docker.com/r/_/redis/tags"))
    }

    @Test func ghcrAndLinuxServer() {
        #expect(UpdateLink.url(image: "ghcr.io/example/indexer:latest", labels: [:]) == URL(string: "https://ghcr.io/example/indexer"))
        #expect(UpdateLink.url(image: "lscr.io/linuxserver/sonarr:latest", labels: [:]) == URL(string: "https://github.com/linuxserver/docker-sonarr/releases"))
    }

    @Test func unknownRegistryHasNoLink() {
        #expect(UpdateLink.url(image: "registry.example.com:5000/team/app:1", labels: [:]) == nil)
    }
}

@MainActor
@Suite struct UpdatesModelTests {
    let server = UUID()
    let images = [DockerImage(id: "i1", tags: ["a/x:1"], digests: ["sha256:old"]), DockerImage(id: "i2", tags: ["a/y:1"], digests: ["sha256:cur"])]

    func fake() async -> FakePortainer {
        let fake = FakePortainer()
        await fake.set(images: images, env: 3)
        await fake.set(containers: [container("zeta", image: "a/y:1", imageID: "i2"), container("alpha", image: "a/x:1", imageID: "i1"),
                                    container("local", image: "mine", imageID: "nope")], env: 3)
        await fake.set(digest: "sha256:new", for: "a/x:1")
        await fake.set(digest: "sha256:cur", for: "a/y:1")
        return fake
    }

    @Test func updatesFirst() async {
        let model = UpdatesModel(server: server, env: 3, client: await fake(), cache: ImageUpdateCache())
        await model.check()
        #expect(model.state.value?.map(\.container.name) == ["alpha", "local", "zeta"])
        #expect(model.state.value?.map(\.status) == [.updateAvailable, .couldNotCheck, .upToDate])
        #expect(model.updateCount == 1)
        #expect(model.state.value?.first?.link == URL(string: "https://hub.docker.com/r/a/x/tags"))
    }

    @Test func usesCacheUntilForced() async {
        let fake = await fake()
        let cache = ImageUpdateCache()
        let model = UpdatesModel(server: server, env: 3, client: fake, cache: cache)
        await model.check()
        await model.check()
        #expect(await fake.count("digest") == 2)
        await model.check(force: true)
        #expect(await fake.count("digest") == 4)
    }

    @Test func markStaleMakesTheNextCheckRunButKeepsTheCount() async {
        let fake = await fake()
        let cache = ImageUpdateCache()
        let model = UpdatesModel(server: server, env: 3, client: fake, cache: cache)
        await model.check()
        let alpha = model.state.value?.first { $0.container.name == "alpha" }?.container.id ?? "missing"
        cache.markStale(server: server, env: 3, dropping: [alpha])
        #expect(!cache.isFresh(server: server, env: 3))
        #expect(cache.results(server: server, env: 3)?.statuses[alpha] == nil)
        #expect(cache.results(server: server, env: 3)?.statuses.isEmpty == false)
        await model.check()
        #expect(await fake.count("digest") == 4)
    }

    @Test func movedTagIsInspectedForItsName() async throws {
        let fake = FakePortainer()
        await fake.set(images: [DockerImage(id: "old", digests: ["sha256:o"]), DockerImage(id: "new", tags: ["a/x:1"], digests: ["sha256:n"])], env: 3)
        await fake.set(containers: [container("moved", image: "sha256:old", imageID: "old")], env: 3)
        let details = try JSONDecoder().decode(ContainerDetails.self, from: Data(#"{"Id":"moved","Config":{"Image":"a/x:1"}}"#.utf8))
        await fake.set(details: details, id: "moved")
        let model = UpdatesModel(server: server, env: 3, client: fake, cache: ImageUpdateCache())
        await model.check()
        #expect(model.state.value?.first?.status == .updateAvailable)
        #expect(model.state.value?.first?.link == URL(string: "https://hub.docker.com/r/a/x/tags"))
    }

    @Test func privateImageUsesItsSignIn() async {
        let fake = await fake()
        let credentials = [RegistryCredential(host: "ghcr.io", username: "me", token: "t")]
        await fake.set(containers: [container("mine", image: "ghcr.io/me/app:1", imageID: "i1")], env: 3)
        await fake.set(digest: "sha256:old", for: "ghcr.io/me/app:1")
        let model = UpdatesModel(server: server, env: 3, client: fake, cache: ImageUpdateCache(), credentials: { credentials })
        await model.check()
        #expect(model.state.value?.first?.status == .upToDate)
        #expect(await fake.registryAuths["ghcr.io/me/app:1"] == RegistryAuth.header(for: "ghcr.io/me/app:1", credentials: credentials))
        #expect(await fake.registryAuths["ghcr.io/me/app:1"] != nil)
    }

    @Test func recreatePullsAndChecksAgain() async throws {
        let fake = await fake()
        let model = UpdatesModel(server: server, env: 3, client: fake, cache: ImageUpdateCache())
        await model.check()
        let row = try #require(model.state.value?.first)
        try await model.recreate(row)
        #expect(await fake.calls.contains("recreate alpha pull=true"))
        #expect(await fake.count("digest") == 4)
    }

    /// UserDefaults of its own, so saved results don't leak between tests.
    func defaults() -> UserDefaults {
        let name = "ImageUpdateCacheTests.\(UUID().uuidString)"
        return UserDefaults(suiteName: name)!
    }

    @Test func savedResultsSurviveANewCache() {
        let defaults = defaults()
        let date = Date(timeIntervalSince1970: 1_000_000)
        ImageUpdateCache(defaults: defaults).store(["c1": .updateAvailable, "c2": .upToDate], server: server, env: 3, at: date)
        let again = ImageUpdateCache(defaults: defaults).results(server: server, env: 3)
        #expect(again?.statuses == ["c1": .updateAvailable, "c2": .upToDate])
        #expect(again?.date == date)
    }

    @Test func oldResultsStillCount() {
        let cache = ImageUpdateCache(defaults: defaults())
        let now = Date.now
        cache.store(["c1": .updateAvailable], server: server, env: 3, at: now.addingTimeInterval(-3 * 3600))
        #expect(cache.results(server: server, env: 3)?.statuses["c1"] == .updateAvailable)
        #expect(!cache.isFresh(server: server, env: 3, maxAge: 3600, now: now))
        #expect(cache.isFresh(server: server, env: 3, maxAge: 4 * 3600, now: now))
        #expect(!cache.isFresh(server: server, env: 4, maxAge: 3600, now: now))
    }

    @Test func refreshRunsOnceWhenDue() async {
        let fake = await fake()
        let cache = ImageUpdateCache(defaults: defaults())
        await cache.refreshIfDue(server: server, env: 3, client: fake, credentials: { [] })
        await cache.refreshIfDue(server: server, env: 3, client: fake, credentials: { [] })
        #expect(await fake.count("digest") == 2)
        #expect(cache.results(server: server, env: 3)?.statuses["alpha"] == .updateAvailable)
    }
}
