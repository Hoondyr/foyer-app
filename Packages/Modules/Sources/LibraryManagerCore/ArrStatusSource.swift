import Core
import Foundation

/// Version, update and health for Sonarr, Radarr (v3) and Lidarr (v1).
public struct ArrStatusSource: ServiceStatusSource {
    let http: HTTPClient
    let instance: ServiceInstance
    let connections: any ConnectionProvider
    let version: APIVersion

    public init(http: HTTPClient, instance: ServiceInstance, connections: any ConnectionProvider, version: APIVersion) {
        self.http = http
        self.instance = instance
        self.connections = connections
        self.version = version
    }

    /// The running version, and the newest release when it isn't installed yet.
    public func versionInfo() async throws(APIError) -> ServerVersionInfo {
        let connection = try await connections.connection(for: instance)
        let status = try await http.send(ManagerAPI.systemStatus(version: version), on: connection)
        // Some setups (Docker images) hide updates; the version alone is still worth showing.
        let updates = (try? await http.send(Endpoint<[UpdateEntry]>.json(.get, "\(version.prefix)/update"), on: connection)) ?? []
        let latest = updates.first { $0.latest == true }
        return ServerVersionInfo(version: status.version, update: latest?.installed == false ? latest?.version : nil)
    }

    public func healthWarnings() async throws(APIError) -> [HealthEntry] {
        let connection = try await connections.connection(for: instance)
        return try await http.send(Endpoint<[HealthEntry]>.json(.get, "\(version.prefix)/health"), on: connection)
    }
}

/// One entry of `api/v3/update`, newest first.
struct UpdateEntry: Decodable, Sendable {
    let version: String?
    let installed: Bool?
    let latest: Bool?
}
