import Foundation

/// Everything Beszel reports for one machine, per part, from its latest record. A list is
/// empty when the machine doesn't report that part, so the screen shows no row for it.
public struct DeviceDetails: Sendable, Hashable {
    public struct CPU: Sendable, Hashable {
        public var usage: Double?
        public var model: String?
        public var cores: Int?
        public var threads: Int?
        /// Per core, in core order.
        public var perCore: [Double]
        /// Label and percentage: User, System, I/O Wait, Steal, IRQ, Soft IRQ, Nice (Idle left out).
        public var breakdown: [Reading]
        public var loadAverage: [Double]
    }

    public struct Memory: Sendable, Hashable {
        /// Bytes.
        public var total: Double?
        public var used: Double?
        public var buffersAndCache: Double?
        public var zfsArc: Double?
        public var swapTotal: Double?
        public var swapUsed: Double?
        public var percent: Double?
    }

    public struct Disk: Sendable, Hashable, Identifiable {
        /// "root" for the main disk, else the agent's name for it.
        public var id: String
        public var name: String
        /// Bytes.
        public var total: Double?
        public var used: Double?
        /// Bytes per second.
        public var read: Double?
        public var write: Double?
        public var totalRead: Double?
        public var totalWritten: Double?
        /// Percent.
        public var utilisation: Double?
        /// Milliseconds.
        public var readWait: Double?
        public var writeWait: Double?
        public var isRoot: Bool
    }

    public struct Interface: Sendable, Hashable, Identifiable {
        public var id: String { name }
        public var name: String
        /// Bytes per second.
        public var upload: Double
        public var download: Double
        /// Bytes.
        public var totalUp: Double?
        public var totalDown: Double?
        /// dBm, Wi-Fi only.
        public var signal: Double?
    }

    public struct Sensor: Sendable, Hashable, Identifiable {
        public var id: String { name }
        public var name: String
        public var celsius: Double
    }

    public struct GPU: Sendable, Hashable, Identifiable {
        public var id: String
        public var name: String
        public var usage: Double?
        /// MB.
        public var memoryUsed: Double?
        public var memoryTotal: Double?
        /// Watts.
        public var power: Double?
        public var engines: [String: Double]
    }

    public struct Reading: Sendable, Hashable, Identifiable {
        public var id: String { name }
        public var name: String
        public var value: Double
    }

    public struct Pool: Sendable, Hashable, Identifiable {
        public var id: String { name }
        public var name: String
        public var health: String?
        /// Bytes.
        public var size: Double?
        public var allocated: Double?
        /// Bytes per second.
        public var read: Double?
        public var write: Double?
    }

    public struct Container: Sendable, Hashable, Identifiable {
        public var id: String { name }
        public var name: String
        public var cpu: Double?
        /// Bytes.
        public var memory: Double?
        /// Bytes per second.
        public var sent: Double?
        public var received: Double?
    }

    public var cpu: CPU
    public var memory: Memory
    public var disks: [Disk]
    public var interfaces: [Interface]
    public var sensors: [Sensor]
    public var gpus: [GPU]
    /// RPM.
    public var fans: [Reading]
    /// Percent.
    public var batteries: [Reading]
    public var pools: [Pool]
    public var drives: [SmartDevice]
    public var containers: [Container]

    static let gigabyte = 1_073_741_824.0
    static let megabyte = 1_048_576.0

    public static func from(
        latest: StatsRecord?, details: SystemDetails?, smart: [SmartDevice] = [], zfs: [ZfsPool] = [],
        containers: ContainerStatsRecord? = nil
    ) -> DeviceDetails {
        let stats = latest?.stats ?? SystemStats()
        let labels = ["User", "System", "I/O Wait", "Steal", "Idle", "IRQ", "Soft IRQ", "Nice"]
        let breakdown = zip(labels, stats.cpuBreakdown).filter { $0.0 != "Idle" }.map { Reading(name: $0.0, value: $0.1) }

        let cpu = CPU(
            usage: stats.cpu, model: details?.cpuModel, cores: details?.cores, threads: details?.threads,
            perCore: stats.cpuCores, breakdown: breakdown, loadAverage: stats.loadAverage
        )

        var memory = Memory(percent: ChartSeries.memoryPercent(stats))
        if stats.memoryBytes.count >= 2 {
            memory.total = stats.memoryBytes[0]
            memory.used = stats.memoryBytes[1]
            memory.buffersAndCache = stats.memoryBytes.count > 2 ? stats.memoryBytes[2] : nil
            memory.zfsArc = stats.memoryBytes.count > 3 && stats.memoryBytes[3] > 0 ? stats.memoryBytes[3] : nil
        } else {
            memory.total = stats.memoryGB.map { $0 * gigabyte } ?? details?.memory
            memory.used = stats.memoryUsedGB.map { $0 * gigabyte }
            memory.buffersAndCache = stats.memoryBuffCacheGB.map { $0 * gigabyte }
            memory.zfsArc = stats.memoryZfsArcGB.flatMap { $0 > 0 ? $0 * gigabyte : nil }
        }
        if stats.swapBytes.count == 2 {
            memory.swapTotal = stats.swapBytes[0]
            memory.swapUsed = stats.swapBytes[1]
        } else {
            memory.swapTotal = stats.swapGB.map { $0 * gigabyte }
            memory.swapUsed = stats.swapUsedGB.map { $0 * gigabyte }
        }

        var disks: [Disk] = []
        if latest != nil, stats.diskTotalGB != nil || !stats.diskIO.isEmpty {
            disks.append(Disk(
                id: "root", name: "Root", total: stats.diskTotalGB.map { $0 * gigabyte }, used: stats.diskUsedGB.map { $0 * gigabyte },
                read: element(stats.diskIO, 0), write: element(stats.diskIO, 1),
                totalRead: element(stats.diskIOTotal, 0), totalWritten: element(stats.diskIOTotal, 1),
                utilisation: element(stats.diskIOStats, 2), readWait: element(stats.diskIOStats, 3), writeWait: element(stats.diskIOStats, 4),
                isRoot: true
            ))
        }
        disks += stats.extraDisks.sorted { $0.key < $1.key }.map { key, disk in
            Disk(
                id: key, name: disk.displayName ?? key, total: disk.totalGB.map { $0 * gigabyte }, used: disk.usedGB.map { $0 * gigabyte },
                read: disk.readBytes, write: disk.writeBytes, totalRead: disk.totalRead, totalWritten: disk.totalWritten,
                utilisation: element(disk.ioStats, 2), readWait: element(disk.ioStats, 3), writeWait: element(disk.ioStats, 4),
                isRoot: false
            )
        }

        let interfaces = stats.interfaces.sorted { $0.key < $1.key }.map { name, values in
            Interface(
                name: name, upload: element(values, 0) ?? 0, download: element(values, 1) ?? 0,
                totalUp: element(values, 2), totalDown: element(values, 3), signal: stats.wifi[name]
            )
        }

        let sensors = stats.temperatures.sorted { $0.key < $1.key }.map { Sensor(name: $0.key, celsius: $0.value) }

        let gpus = stats.gpus.sorted { $0.key < $1.key }.map { id, gpu in
            GPU(id: id, name: gpu.name ?? "GPU \(id)", usage: gpu.usage, memoryUsed: gpu.memoryUsed, memoryTotal: gpu.memoryTotal,
                power: gpu.power, engines: gpu.engines)
        }

        // Pools: the pool list's sizes and health, with read and write from the latest record.
        var pools = zfs.map { pool in
            Pool(name: pool.name, health: pool.health, size: pool.size, allocated: pool.allocated,
                 read: stats.zfsPools[pool.name]?.readBytes, write: stats.zfsPools[pool.name]?.writeBytes)
        }
        for (key, pool) in stats.zfsPools.sorted(by: { $0.key < $1.key }) where !pools.contains(where: { $0.name == (pool.name ?? key) }) {
            pools.append(Pool(name: pool.name ?? key, health: pool.health, size: pool.totalGB.map { $0 * gigabyte },
                              allocated: pool.usedGB.map { $0 * gigabyte }, read: pool.readBytes, write: pool.writeBytes))
        }

        let containerRows = (containers?.containers ?? []).sorted { $0.name < $1.name }.map { stat in
            Container(name: stat.name, cpu: stat.cpu, memory: stat.memory.map { $0 * megabyte },
                      sent: element(stat.bandwidth, 0), received: element(stat.bandwidth, 1))
        }

        return DeviceDetails(
            cpu: cpu, memory: memory, disks: disks, interfaces: interfaces, sensors: sensors, gpus: gpus,
            fans: stats.fans.sorted { $0.key < $1.key }.map { Reading(name: $0.key, value: $0.value) },
            batteries: stats.batteries.sorted { $0.key < $1.key }.map { Reading(name: $0.key, value: $0.value) },
            pools: pools, drives: smart, containers: containerRows
        )
    }

    private static func element(_ array: [Double], _ index: Int) -> Double? {
        array.count > index ? array[index] : nil
    }
}
