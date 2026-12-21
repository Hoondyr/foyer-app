import Core
import Foundation

/// Tracearr as a machine: one media machine that joins the card picked in its server form (or
/// the machine with Tracearr's host), where it adds the Media tile. Down when Tracearr doesn't
/// answer or a media server it watches is down; it never fails the Machines card, because
/// Tracearr's own Home cards already name it in the banner.
public struct TracearrMachines: MachineSource {
    let instance: ServiceInstance
    let client: any TracearrServicing

    public init(instance: ServiceInstance, client: any TracearrServicing) {
        self.instance = instance
        self.client = client
    }

    public func machines() async throws(APIError) -> [MachineSummary] {
        let status: MachineStatus
        var streams: Int?
        do {
            let servers = try await client.servers().servers
            status = servers.contains { $0.problem != nil } ? .down : .up
            streams = servers.reduce(0) { $0 + $1.activeStreams }
        } catch {
            if case .cancelled = error { throw error }
            status = .down
        }
        return [MachineSummary(
            id: MachineID(server: instance.id, key: "media"), name: instance.name, host: instance.baseURL.host(),
            status: status, kindID: instance.kindID, serverName: instance.name,
            role: .media, pick: MachinePick(saved: instance.machine), activeStreams: streams
        )]
    }
}
