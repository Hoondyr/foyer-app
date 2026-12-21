import Core
import Foundation

/// Tracearr on the status board: its version, and a warning per media server that is down
/// or rejects Tracearr's sign-in (fixed under Settings › Servers in Tracearr).
public struct TracearrStatus: ServiceStatusSource {
    let client: any TracearrServicing

    public init(client: any TracearrServicing) {
        self.client = client
    }

    public func versionInfo() async throws(APIError) -> ServerVersionInfo {
        ServerVersionInfo(version: try await client.servers().tracearrVersion, update: nil)
    }

    public func healthWarnings() async throws(APIError) -> [HealthEntry] {
        try await client.servers().servers.compactMap { server in
            server.problem.map { HealthEntry(source: "TracearrMediaServer", type: "error", message: $0) }
        }
    }
}
