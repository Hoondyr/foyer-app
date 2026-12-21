import Core
import Foundation
import Testing
@testable import PortainerCore

private func container(_ name: String, image: String = "", state: ContainerState = .running,
                       volumes: [String] = [], networks: [String] = []) -> DockerContainer {
    DockerContainer(id: name, name: name, image: "x", state: state, imageID: image, volumes: volumes, networks: networks)
}

@MainActor
@Suite struct ImagesModelTests {
    let images = [
        DockerImage(id: "i1", tags: ["sonarr:latest"]),
        DockerImage(id: "i2", tags: ["alpine:3"]),
        DockerImage(id: "i3", tags: []),
        DockerImage(id: "i4", tags: ["old:1"]),
    ]

    func fake() async -> FakePortainer {
        let fake = FakePortainer()
        await fake.set(images: images, env: 3)
        await fake.set(containers: [container("sonarr", image: "i1"), container("job", image: "i2", state: .exited)], env: 3)
        return fake
    }

    @Test func unusedImagesHaveNoContainers() async {
        let model = ImagesModel(env: 3, client: await fake())
        await model.load()
        let rows = model.state.value ?? []
        #expect(rows.first { $0.id == "i1" }?.usedBy == ["sonarr"])
        #expect(rows.first { $0.id == "i4" }?.isUnused == true)
    }

    @Test func stoppedContainersStillUseTheirImages() async {
        let model = ImagesModel(env: 3, client: await fake())
        await model.load()
        #expect(model.state.value?.first { $0.id == "i2" }?.isUnused == false)
    }

    @Test func untaggedImagesSortLast() async {
        let model = ImagesModel(env: 3, client: await fake())
        await model.load()
        #expect(model.state.value?.map(\.title) == ["alpine:3", "old:1", "sonarr:latest", "Untagged"])
    }

    @Test func actionsReloadEvenAfterFailure() async {
        let fake = await fake()
        let model = ImagesModel(env: 3, client: fake)
        await model.load()
        await fake.failResources(.server(status: 409, message: "in use"))
        let before = await fake.count("images")
        let row = model.state.value?.first { $0.id == "i1" }
        await #expect(throws: APIError.self) { try await model.remove(#require(row)) }
        #expect(await fake.count("images") == before + 1)
        #expect(await fake.calls.contains("remove image i1"))
    }
}

@MainActor
@Suite struct VolumesModelTests {
    @Test func stoppedContainersStillUseTheirVolumes() async {
        let fake = FakePortainer()
        await fake.set(volumes: [DockerVolume(name: "data"), DockerVolume(name: "orphan")], env: 3)
        await fake.set(containers: [container("job", state: .exited, volumes: ["data"])], env: 3)
        let model = VolumesModel(env: 3, client: fake)
        await model.load()
        #expect(model.state.value?.map(\.isUnused) == [false, true])
        #expect(model.state.value?.first?.usedBy == ["job"])
    }

    @Test func pruneReportsCount() async throws {
        let fake = FakePortainer()
        await fake.set(pruneResult: PruneResult(count: 2, reclaimed: 2048))
        let model = VolumesModel(env: 3, client: fake)
        #expect(try await model.pruneUnused() == PruneResult(count: 2, reclaimed: 2048))
        #expect(await fake.calls.contains("prune volumes"))
    }
}

@MainActor
@Suite struct NetworksModelTests {
    func fake() async -> FakePortainer {
        let fake = FakePortainer()
        await fake.set(networks: [DockerNetwork(id: "n1", name: "bridge"), DockerNetwork(id: "n2", name: "media_default")], env: 3)
        await fake.set(containers: [container("sonarr", networks: ["media_default"]), container("radarr", networks: ["media_default", "bridge"])], env: 3)
        return fake
    }

    @Test func containersAreListedPerNetwork() async {
        let model = NetworksModel(env: 3, client: await fake())
        await model.load()
        #expect(model.state.value?.map(\.containers) == [["radarr"], ["radarr", "sonarr"]])
    }

    @Test func builtInNetworksCannotBeRemoved() async throws {
        let fake = await fake()
        let model = NetworksModel(env: 3, client: fake)
        await model.load()
        let bridge = try #require(model.state.value?.first)
        #expect(!bridge.canRemove)
        try await model.remove(bridge)
        #expect(await fake.count("remove network") == 0)
        let media = try #require(model.state.value?.last)
        #expect(media.canRemove)
        try await model.remove(media)
        #expect(await fake.calls.contains("remove network n2"))
    }
}
