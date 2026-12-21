import Core
import Foundation

// Beszel v0.21.2 records (PocketBase collections). Every field is optional or defaults to empty,
// so an older agent or a newer hub never breaks a whole list.

extension KeyedDecodingContainer {
    /// The value, or nil when it's missing, null or of another type.
    func lenient<T: Decodable>(_ type: T.Type, _ key: Key) -> T? {
        (try? decodeIfPresent(type, forKey: key)) ?? nil
    }
}

/// One PocketBase page of records.
struct RecordList<Item: Decodable>: Decodable {
    let items: [Item]

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // A record that can't be read is skipped so it doesn't hide the others.
        items = try c.decode([Skippable].self, forKey: .items).compactMap(\.value)
    }

    enum CodingKeys: String, CodingKey { case items }

    private struct Skippable: Decodable {
        let value: Item?
        init(from decoder: any Decoder) throws { value = try? Item(from: decoder) }
    }
}

extension RecordList: Sendable where Item: Sendable {}

/// A machine Beszel watches (`systems`).
public struct BeszelSystem: Decodable, Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let status: MachineStatus
    public let host: String?
    public let port: String?
    public let info: SystemInfo
    public let updated: Date?

    public init(id: String, name: String, status: MachineStatus, host: String? = nil, port: String? = nil, info: SystemInfo = SystemInfo(), updated: Date? = nil) {
        self.id = id
        self.name = name
        self.status = status
        self.host = host
        self.port = port
        self.info = info
        self.updated = updated
    }

    enum CodingKeys: String, CodingKey { case id, name, status, host, port, info, updated }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = c.lenient(String.self, .name) ?? id
        status = c.lenient(MachineStatus.self, .status) ?? .unknown
        host = c.lenient(String.self, .host)
        port = c.lenient(String.self, .port)
        info = c.lenient(SystemInfo.self, .info) ?? SystemInfo()
        updated = c.lenient(Date.self, .updated)
    }
}

/// The latest numbers a system reported (`systems.info`).
public struct SystemInfo: Decodable, Hashable, Sendable {
    public var uptime: TimeInterval?
    public var cpu: Double?
    public var memoryPercent: Double?
    public var diskPercent: Double?
    public var temperature: Double?
    public var loadAverage: [Double]
    public var bandwidth: Double?
    public var extraDiskPercent: [String: Double]
    /// [services, failed]
    public var services: [Int]
    /// [updates, security]
    public var packageUpdates: [Int]
    public var agentVersion: String?
    public var threads: Int?
    public var gpuPercent: Double?
    /// [running, with issues]
    public var containers: [Int]

    public init(uptime: TimeInterval? = nil, cpu: Double? = nil, memoryPercent: Double? = nil, diskPercent: Double? = nil, temperature: Double? = nil) {
        self.uptime = uptime
        self.cpu = cpu
        self.memoryPercent = memoryPercent
        self.diskPercent = diskPercent
        self.temperature = temperature
        loadAverage = []
        extraDiskPercent = [:]
        services = []
        packageUpdates = []
        containers = []
    }

    enum CodingKeys: String, CodingKey {
        case u, cpu, mp, dp, dt, la, bb, efs, sv, pu, v, t, g, cn
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uptime = c.lenient(Double.self, .u)
        cpu = c.lenient(Double.self, .cpu)
        memoryPercent = c.lenient(Double.self, .mp)
        diskPercent = c.lenient(Double.self, .dp)
        temperature = c.lenient(Double.self, .dt)
        loadAverage = c.lenient([Double].self, .la) ?? []
        bandwidth = c.lenient(Double.self, .bb)
        extraDiskPercent = c.lenient([String: Double].self, .efs) ?? [:]
        services = c.lenient([Int].self, .sv) ?? []
        packageUpdates = c.lenient([Int].self, .pu) ?? []
        agentVersion = c.lenient(String.self, .v)
        threads = c.lenient(Int.self, .t)
        gpuPercent = c.lenient(Double.self, .g)
        containers = c.lenient([Int].self, .cn) ?? []
    }
}

/// Hardware and OS facts (`system_details`).
public struct SystemDetails: Decodable, Hashable, Sendable {
    public let hostname: String?
    public let osName: String?
    public let kernel: String?
    public let cpuModel: String?
    public let arch: String?
    public let cores: Int?
    public let threads: Int?
    /// Bytes.
    public let memory: Double?

    enum CodingKeys: String, CodingKey {
        case hostname, os_name, kernel, cpu, arch, cores, threads, memory
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hostname = c.lenient(String.self, .hostname)
        osName = c.lenient(String.self, .os_name)
        kernel = c.lenient(String.self, .kernel)
        cpuModel = c.lenient(String.self, .cpu)
        arch = c.lenient(String.self, .arch)
        cores = c.lenient(Int.self, .cores)
        threads = c.lenient(Int.self, .threads)
        memory = c.lenient(Double.self, .memory)
    }
}

/// One point of a system's history (`system_stats`).
public struct StatsRecord: Decodable, Hashable, Sendable {
    public let created: Date
    public let stats: SystemStats

    public init(created: Date, stats: SystemStats) {
        self.created = created
        self.stats = stats
    }

    enum CodingKeys: String, CodingKey { case created, stats }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        created = try c.decode(Date.self, forKey: .created)
        stats = c.lenient(SystemStats.self, .stats) ?? SystemStats()
    }
}

/// Everything one stats record can hold. Sizes in bytes unless named GB; speeds in bytes per second.
public struct SystemStats: Decodable, Hashable, Sendable {
    public var cpu: Double?
    /// [user, system, iowait, steal, idle, irq, softirq, nice]
    public var cpuBreakdown: [Double] = []
    public var cpuCores: [Double] = []
    public var loadAverage: [Double] = []
    /// [total, used, buff/cache, zfs arc]
    public var memoryBytes: [Double] = []
    public var memoryPercent: Double?
    /// Older agents: GB.
    public var memoryGB: Double?
    public var memoryUsedGB: Double?
    public var memoryBuffCacheGB: Double?
    public var memoryZfsArcGB: Double?
    /// [total, used]
    public var swapBytes: [Double] = []
    public var swapGB: Double?
    public var swapUsedGB: Double?
    public var diskTotalGB: Double?
    public var diskUsedGB: Double?
    public var diskPercent: Double?
    /// [read, write] per second
    public var diskIO: [Double] = []
    /// [read time %, write time %, utilisation %, read wait ms, write wait ms, weighted %]
    public var diskIOStats: [Double] = []
    /// [total read, total written]
    public var diskIOTotal: [Double] = []
    /// [sent, received] per second
    public var bandwidth: [Double] = []
    /// Older agents: MB per second.
    public var networkSentMB: Double?
    public var networkReceivedMB: Double?
    /// name → [up per second, down per second, total up, total down]
    public var interfaces: [String: [Double]] = [:]
    public var temperatures: [String: Double] = [:]
    public var extraDisks: [String: ExtraDisk] = [:]
    public var gpus: [String: GPUStats] = [:]
    public var fans: [String: Double] = [:]
    public var batteries: [String: Double] = [:]
    public var zfsPools: [String: ZfsStats] = [:]
    /// interface → dBm
    public var wifi: [String: Double] = [:]

    public init(cpu: Double? = nil) {
        self.cpu = cpu
    }

    enum CodingKeys: String, CodingKey {
        case cpu, cpub, cpus, la, mem, mp, m, mu, mb, mz, swap, s, su, d, du, dp, dio, dios, diot, b, ns, nr, ni, t, efs, g, f, bats, z, wf
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        cpu = c.lenient(Double.self, .cpu)
        cpuBreakdown = c.lenient([Double].self, .cpub) ?? []
        cpuCores = c.lenient([Double].self, .cpus) ?? []
        loadAverage = c.lenient([Double].self, .la) ?? []
        memoryBytes = c.lenient([Double].self, .mem) ?? []
        memoryPercent = c.lenient(Double.self, .mp)
        memoryGB = c.lenient(Double.self, .m)
        memoryUsedGB = c.lenient(Double.self, .mu)
        memoryBuffCacheGB = c.lenient(Double.self, .mb)
        memoryZfsArcGB = c.lenient(Double.self, .mz)
        swapBytes = c.lenient([Double].self, .swap) ?? []
        swapGB = c.lenient(Double.self, .s)
        swapUsedGB = c.lenient(Double.self, .su)
        diskTotalGB = c.lenient(Double.self, .d)
        diskUsedGB = c.lenient(Double.self, .du)
        diskPercent = c.lenient(Double.self, .dp)
        diskIO = c.lenient([Double].self, .dio) ?? []
        diskIOStats = c.lenient([Double].self, .dios) ?? []
        diskIOTotal = c.lenient([Double].self, .diot) ?? []
        bandwidth = c.lenient([Double].self, .b) ?? []
        networkSentMB = c.lenient(Double.self, .ns)
        networkReceivedMB = c.lenient(Double.self, .nr)
        interfaces = c.lenient([String: [Double]].self, .ni) ?? [:]
        temperatures = c.lenient([String: Double].self, .t) ?? [:]
        extraDisks = c.lenient([String: ExtraDisk].self, .efs) ?? [:]
        gpus = c.lenient([String: GPUStats].self, .g) ?? [:]
        fans = c.lenient([String: Double].self, .f) ?? [:]
        batteries = c.lenient([String: Double].self, .bats) ?? [:]
        zfsPools = c.lenient([String: ZfsStats].self, .z) ?? [:]
        wifi = c.lenient([String: Double].self, .wf) ?? [:]
    }
}

/// A disk or filesystem other than the root one.
public struct ExtraDisk: Decodable, Hashable, Sendable {
    public var displayName: String?
    public var totalGB: Double?
    public var usedGB: Double?
    /// Per second.
    public var readBytes: Double?
    public var writeBytes: Double?
    public var totalRead: Double?
    public var totalWritten: Double?
    public var ioStats: [Double] = []

    public init(displayName: String? = nil, totalGB: Double? = nil, usedGB: Double? = nil, readBytes: Double? = nil, writeBytes: Double? = nil) {
        self.displayName = displayName
        self.totalGB = totalGB
        self.usedGB = usedGB
        self.readBytes = readBytes
        self.writeBytes = writeBytes
    }

    enum CodingKeys: String, CodingKey { case n, d, du, rb, wb, tr, tw, dios, r, w }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        displayName = c.lenient(String.self, .n)
        totalGB = c.lenient(Double.self, .d)
        usedGB = c.lenient(Double.self, .du)
        // Agents before 0.13 sent MB per second as r and w.
        readBytes = c.lenient(Double.self, .rb) ?? c.lenient(Double.self, .r).map { $0 * 1_048_576 }
        writeBytes = c.lenient(Double.self, .wb) ?? c.lenient(Double.self, .w).map { $0 * 1_048_576 }
        totalRead = c.lenient(Double.self, .tr)
        totalWritten = c.lenient(Double.self, .tw)
        ioStats = c.lenient([Double].self, .dios) ?? []
    }
}

public struct GPUStats: Decodable, Hashable, Sendable {
    public var name: String?
    /// MB.
    public var memoryUsed: Double?
    public var memoryTotal: Double?
    public var usage: Double?
    /// Watts.
    public var power: Double?
    public var packagePower: Double?
    public var engines: [String: Double] = [:]

    enum CodingKeys: String, CodingKey { case n, mu, mt, u, p, pp, e }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = c.lenient(String.self, .n)
        memoryUsed = c.lenient(Double.self, .mu)
        memoryTotal = c.lenient(Double.self, .mt)
        usage = c.lenient(Double.self, .u)
        power = c.lenient(Double.self, .p)
        packagePower = c.lenient(Double.self, .pp)
        engines = c.lenient([String: Double].self, .e) ?? [:]
    }
}

public struct ZfsStats: Decodable, Hashable, Sendable {
    public var name: String?
    public var totalGB: Double?
    public var usedGB: Double?
    public var readBytes: Double?
    public var writeBytes: Double?
    public var health: String?

    enum CodingKeys: String, CodingKey { case n, d, du, rb, wb, h }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = c.lenient(String.self, .n)
        totalGB = c.lenient(Double.self, .d)
        usedGB = c.lenient(Double.self, .du)
        readBytes = c.lenient(Double.self, .rb)
        writeBytes = c.lenient(Double.self, .wb)
        health = c.lenient(String.self, .h)
    }
}

/// One point of per-container history (`container_stats`).
public struct ContainerStatsRecord: Decodable, Hashable, Sendable {
    public let created: Date
    public let containers: [ContainerStat]

    enum CodingKeys: String, CodingKey { case created, stats }

    public init(created: Date, containers: [ContainerStat]) {
        self.created = created
        self.containers = containers
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        created = try c.decode(Date.self, forKey: .created)
        containers = c.lenient([ContainerStat].self, .stats) ?? []
    }
}

public struct ContainerStat: Decodable, Hashable, Sendable {
    public var name: String
    public var cpu: Double?
    /// MB.
    public var memory: Double?
    /// [sent, received] bytes per second.
    public var bandwidth: [Double] = []

    enum CodingKeys: String, CodingKey { case n, c, m, b, ns, nr }

    public init(name: String, cpu: Double? = nil, memory: Double? = nil, bandwidth: [Double] = []) {
        self.name = name
        self.cpu = cpu
        self.memory = memory
        self.bandwidth = bandwidth
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = c.lenient(String.self, .n) ?? ""
        cpu = c.lenient(Double.self, .c)
        memory = c.lenient(Double.self, .m)
        if let bytes = c.lenient([Double].self, .b) {
            bandwidth = bytes
        } else if let sent = c.lenient(Double.self, .ns), let received = c.lenient(Double.self, .nr) {
            bandwidth = [sent * 1_048_576, received * 1_048_576]
        }
    }
}

/// A container as Beszel lists it now (`containers`).
public struct BeszelContainer: Decodable, Hashable, Sendable, Identifiable {
    public enum Health: Int, Sendable, Hashable { case none = 0, starting, healthy, unhealthy }

    public let id: String
    public let name: String
    public let status: String?
    public let health: Health
    public let cpu: Double?
    public let memory: Double?
    public let network: Double?
    public let image: String?

    enum CodingKeys: String, CodingKey { case id, name, status, health, cpu, memory, net, image }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = c.lenient(String.self, .name) ?? id
        status = c.lenient(String.self, .status)
        health = c.lenient(Int.self, .health).flatMap(Health.init(rawValue:)) ?? .none
        cpu = c.lenient(Double.self, .cpu)
        memory = c.lenient(Double.self, .memory)
        network = c.lenient(Double.self, .net)
        image = c.lenient(String.self, .image)
    }
}

/// An alert rule on a system (`alerts`), read only.
public struct BeszelAlert: Decodable, Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let value: Double?
    /// Minutes the condition must last.
    public let minutes: Double?
    public let triggered: Bool

    enum CodingKeys: String, CodingKey { case id, name, value, min, triggered }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = c.lenient(String.self, .name) ?? ""
        value = c.lenient(Double.self, .value)
        minutes = c.lenient(Double.self, .min)
        triggered = c.lenient(Bool.self, .triggered) ?? false
    }
}

/// A drive's S.M.A.R.T. summary (`smart_devices`).
public struct SmartDevice: Decodable, Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let model: String?
    public let state: String?
    /// Bytes.
    public let capacity: Double?
    public let temperature: Double?
    public let powerOnHours: Double?
    public let powerCycles: Double?
    public let type: String?

    enum CodingKeys: String, CodingKey { case id, name, model, state, capacity, temp, hours, cycles, type }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = c.lenient(String.self, .name) ?? id
        model = c.lenient(String.self, .model)
        state = c.lenient(String.self, .state)
        capacity = c.lenient(Double.self, .capacity)
        temperature = c.lenient(Double.self, .temp)
        powerOnHours = c.lenient(Double.self, .hours)
        powerCycles = c.lenient(Double.self, .cycles)
        type = c.lenient(String.self, .type)
    }
}

/// A ZFS pool's health and size (`zfs_pools`).
public struct ZfsPool: Decodable, Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let health: String?
    public let size: Double?
    public let allocated: Double?
    public let free: Double?

    enum CodingKeys: String, CodingKey { case id, name, health, size, alloc, free }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = c.lenient(String.self, .name) ?? id
        health = c.lenient(String.self, .health)
        size = c.lenient(Double.self, .size)
        allocated = c.lenient(Double.self, .alloc)
        free = c.lenient(Double.self, .free)
    }
}

/// The chart ranges the machine screen offers, as Beszel's web UI maps them to record types.
public enum ChartRange: String, CaseIterable, Sendable, Hashable {
    case hour = "1m"
    case halfDay = "10m"
    case day = "20m"
    case week = "120m"

    public var span: TimeInterval {
        switch self {
        case .hour: 3600
        case .halfDay: 12 * 3600
        case .day: 24 * 3600
        case .week: 7 * 24 * 3600
        }
    }

    public var title: String {
        switch self {
        case .hour: "1 Hour"
        case .halfDay: "12 Hours"
        case .day: "24 Hours"
        case .week: "1 Week"
        }
    }
}
