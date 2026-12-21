import Core
import Foundation
import Observation

/// An image and the containers (running or not) that use it.
public struct ImageRow: Identifiable, Hashable, Sendable {
    public let image: DockerImage
    public let usedBy: [String]
    public var id: String { image.id }
    public var isUnused: Bool { usedBy.isEmpty }
    /// The first tag, or "Untagged".
    public var title: String { image.tags.first ?? "Untagged" }
}

/// A volume and the containers that mount it.
public struct VolumeRow: Identifiable, Hashable, Sendable {
    public let volume: DockerVolume
    public let usedBy: [String]
    public var id: String { volume.name }
    public var isUnused: Bool { usedBy.isEmpty }
}

/// A network and the containers on it.
public struct NetworkRow: Identifiable, Hashable, Sendable {
    public let network: DockerNetwork
    public let containers: [String]
    public var id: String { network.id }
    public var canRemove: Bool { !network.isBuiltIn }
}

/// Runs an action, then reloads even when it failed, so no row is left stale.
@MainActor
private func reloading(_ work: () async throws(APIError) -> Void, reload: () async -> Void) async throws(APIError) {
    do throws(APIError) {
        try await work()
    } catch {
        await reload()
        throw error
    }
    await reload()
}

private func sortedNames(_ containers: [DockerContainer]) -> [String] {
    containers.map(\.name).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
}

/// One environment's images: which are unused, pull, remove and Remove Unused.
@MainActor
@Observable
public final class ImagesModel {
    public private(set) var state: Loadable<[ImageRow]> = .idle
    public var search = ""
    public let env: Int
    @ObservationIgnored private let client: any PortainerServicing

    public init(env: Int, client: any PortainerServicing) {
        self.env = env
        self.client = client
    }

    public func load() async {
        let previous = state.value
        state = .loading(previous: previous)
        do throws(APIError) {
            let images = try await client.images(env: env)
            let containers = try await client.containers(env: env)
            let byImage = Dictionary(grouping: containers, by: \.imageID)
            let rows = images.map { ImageRow(image: $0, usedBy: sortedNames(byImage[$0.id] ?? [])) }
            state = .loaded(rows.sorted { a, b in
                switch (a.image.tags.first, b.image.tags.first) {
                case (nil, nil): a.image.created ?? .distantPast > b.image.created ?? .distantPast
                case (nil, _): false
                case (_, nil): true
                case let (x?, y?): x.localizedCaseInsensitiveCompare(y) == .orderedAscending
                }
            })
        } catch {
            state = error == .cancelled ? .restoring(previous) : .failed(error, previous: previous)
        }
    }

    public var visibleRows: [ImageRow] {
        let needle = search.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return state.value ?? [] }
        return (state.value ?? []).filter { row in row.image.tags.contains { $0.localizedCaseInsensitiveContains(needle) } }
    }

    public func pull(_ reference: String) async throws(APIError) {
        try await reloading({ () async throws(APIError) in try await client.pullImage(env: env, reference: reference) }, reload: load)
    }

    public func remove(_ row: ImageRow) async throws(APIError) {
        try await reloading({ () async throws(APIError) in try await client.removeImage(env: env, id: row.image.id) }, reload: load)
    }

    public func pruneUnused() async throws(APIError) -> PruneResult {
        var result = PruneResult(count: 0, reclaimed: 0)
        try await reloading({ () async throws(APIError) in result = try await client.pruneImages(env: env) }, reload: load)
        return result
    }
}

/// One environment's volumes: which are unused, remove and Remove Unused.
@MainActor
@Observable
public final class VolumesModel {
    public private(set) var state: Loadable<[VolumeRow]> = .idle
    public let env: Int
    @ObservationIgnored private let client: any PortainerServicing

    public init(env: Int, client: any PortainerServicing) {
        self.env = env
        self.client = client
    }

    public func load() async {
        let previous = state.value
        state = .loading(previous: previous)
        do throws(APIError) {
            let volumes = try await client.volumes(env: env)
            let containers = try await client.containers(env: env)
            state = .loaded(volumes
                .map { volume in VolumeRow(volume: volume, usedBy: sortedNames(containers.filter { $0.volumes.contains(volume.name) })) }
                .sorted { $0.volume.name.localizedCaseInsensitiveCompare($1.volume.name) == .orderedAscending })
        } catch {
            state = error == .cancelled ? .restoring(previous) : .failed(error, previous: previous)
        }
    }

    public func remove(_ row: VolumeRow) async throws(APIError) {
        try await reloading({ () async throws(APIError) in try await client.removeVolume(env: env, name: row.volume.name) }, reload: load)
    }

    public func pruneUnused() async throws(APIError) -> PruneResult {
        var result = PruneResult(count: 0, reclaimed: 0)
        try await reloading({ () async throws(APIError) in result = try await client.pruneVolumes(env: env) }, reload: load)
        return result
    }
}

/// One environment's networks with their containers; built-in ones can't be removed.
@MainActor
@Observable
public final class NetworksModel {
    public private(set) var state: Loadable<[NetworkRow]> = .idle
    public let env: Int
    @ObservationIgnored private let client: any PortainerServicing

    public init(env: Int, client: any PortainerServicing) {
        self.env = env
        self.client = client
    }

    public func load() async {
        let previous = state.value
        state = .loading(previous: previous)
        do throws(APIError) {
            let networks = try await client.networks(env: env)
            let containers = try await client.containers(env: env)
            state = .loaded(networks
                .map { network in NetworkRow(network: network, containers: sortedNames(containers.filter { $0.networks.contains(network.name) })) }
                .sorted { $0.network.name.localizedCaseInsensitiveCompare($1.network.name) == .orderedAscending })
        } catch {
            state = error == .cancelled ? .restoring(previous) : .failed(error, previous: previous)
        }
    }

    public func remove(_ row: NetworkRow) async throws(APIError) {
        guard row.canRemove else { return }
        try await reloading({ () async throws(APIError) in try await client.removeNetwork(env: env, id: row.network.id) }, reload: load)
    }
}
