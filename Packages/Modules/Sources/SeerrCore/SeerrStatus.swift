import Core
import Foundation

/// Seerr on Home's Status card: its version and whether a newer release is out. Seerr has no
/// health list, so there are no warnings.
public struct SeerrStatus: ServiceStatusSource {
    let client: any SeerrServicing

    public init(client: any SeerrServicing) {
        self.client = client
    }

    public func versionInfo() async throws(APIError) -> ServerVersionInfo {
        let status = try await client.status(checkUpdate: true)
        return ServerVersionInfo(version: status.version.isEmpty ? nil : status.version, update: status.updateAvailable ? "Update available" : nil)
    }

    public func healthWarnings() async throws(APIError) -> [HealthEntry] { [] }
}
