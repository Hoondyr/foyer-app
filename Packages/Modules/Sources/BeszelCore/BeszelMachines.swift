import Core
import Foundation

/// A Beszel hub's systems as machine cards on Home.
public struct BeszelMachines: MachineSource {
    let server: ServerTag
    let client: any BeszelServicing

    public init(server: ServerTag, client: any BeszelServicing) {
        self.server = server
        self.client = client
    }

    public func machines() async throws(APIError) -> [MachineSummary] {
        let systems = try await client.systems()
        let client = client
        // Drive sizes come from each up system's newest stats record; a failed fetch keeps
        // the percentages alone.
        let latest = await withTaskGroup(of: (String, StatsRecord?).self) { group in
            for system in systems where system.status == .up {
                group.addTask { (system.id, try? await client.latestStats(system: system.id)) }
            }
            return await group.reduce(into: [String: StatsRecord]()) { result, pair in
                if let record = pair.1 { result[pair.0] = record }
            }
        }
        return systems.map { Self.summary($0, server: server, latest: latest[$0.id]?.stats) }
    }

    static func summary(_ system: BeszelSystem, server: ServerTag, latest: SystemStats? = nil) -> MachineSummary {
        let isUp = system.status == .up
        return MachineSummary(
            id: MachineID(server: server.id, key: system.id),
            name: system.name,
            host: system.host,
            status: system.status,
            cpu: isUp ? system.info.cpu : nil,
            memory: isUp ? system.info.memoryPercent : nil,
            disk: isUp ? system.info.diskPercent : nil,
            disks: isUp ? disks(system.info, latest: latest) : [],
            temperature: isUp ? system.info.temperature : nil,
            uptime: isUp ? system.info.uptime : nil,
            lastSeen: system.updated,
            kindID: "beszel",
            serverName: server.name,
            load: isUp ? system.info.loadAverage.first : nil,
            threads: isUp ? system.info.threads : nil,
            networkBytesPerSecond: isUp ? system.info.bandwidth : nil,
            networkDown: isUp ? latest.flatMap(ChartSeries.received) : nil,
            networkUp: isUp ? latest.flatMap(ChartSeries.sent) : nil
        )
    }

    /// The main disk as "Root", then the agent's other disks by name.
    static func disks(_ info: SystemInfo, latest: SystemStats? = nil) -> [DiskUsage] {
        let root = info.diskPercent.map { [DiskUsage(name: "Root", percent: $0, usedGB: latest?.diskUsedGB, totalGB: latest?.diskTotalGB)] } ?? []
        let others = info.extraDiskPercent
            .sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
            .map { DiskUsage(name: $0.key, percent: $0.value, usedGB: latest?.extraDisks[$0.key]?.usedGB, totalGB: latest?.extraDisks[$0.key]?.totalGB) }
        return root + others
    }
}
