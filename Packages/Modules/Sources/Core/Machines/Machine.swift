import Foundation

/// Which machine on which server. The same computer watched by two hubs is two of these.
public struct MachineID: Hashable, Sendable {
    public let server: UUID
    /// The source's own id for the machine (a Beszel system id).
    public let key: String

    public init(server: UUID, key: String) {
        self.server = server
        self.key = key
    }
}

/// A machine's state, coloured as Beszel's web UI does.
public enum MachineStatus: String, Sendable, Hashable, LenientEnum {
    case up, down, paused, pending, unknown

    /// Down machines come first, up machines last.
    public var sortRank: Int {
        switch self {
        case .down: 0
        case .paused: 1
        case .pending: 2
        case .unknown: 3
        case .up: 4
        }
    }
}

/// What a card on Home shows for one machine.
public struct MachineSummary: Identifiable, Hashable, Sendable {
    public let id: MachineID
    public var name: String
    public var host: String?
    public var status: MachineStatus
    /// Percentages, 0 to 100.
    public var cpu: Double?
    public var memory: Double?
    public var disk: Double?
    /// Every disk the machine reports, the main one ("Root") first.
    public var disks: [DiskUsage]
    /// Degrees Celsius.
    public var temperature: Double?
    public var uptime: TimeInterval?
    public var lastSeen: Date?
    public var kindID: String
    public var serverName: String
    /// What the source knows about: system metrics (Beszel) or Docker (Portainer).
    public var role: MachineRole
    /// Container counts when Docker runs here (Portainer).
    public var docker: DockerSummary?
    /// The Docker host's own name (`docker info`), for matching with Beszel.
    public var dockerName: String?
    /// Machines from other sources shown on this card (a Portainer environment, an SSH host).
    public var joined: [MachineSummary]
    /// For an SSH host: the card it joins.
    public var pick: MachinePick
    /// One-minute load average, logical CPU count and network traffic in bytes per second
    /// (down, up, and both directions when the split is missing), when the source reports
    /// them (Beszel), for Home's machine card.
    public var load: Double?
    public var threads: Int?
    public var networkBytesPerSecond: Double?
    public var networkDown: Double?
    public var networkUp: Double?
    /// Streams playing now, for a media machine (Tracearr's Media tile).
    public var activeStreams: Int?

    public init(
        id: MachineID, name: String, host: String? = nil, status: MachineStatus,
        cpu: Double? = nil, memory: Double? = nil, disk: Double? = nil, disks: [DiskUsage] = [], temperature: Double? = nil,
        uptime: TimeInterval? = nil, lastSeen: Date? = nil, kindID: String, serverName: String,
        role: MachineRole = .metrics, docker: DockerSummary? = nil, dockerName: String? = nil, joined: [MachineSummary] = [],
        pick: MachinePick = .automatic, load: Double? = nil, threads: Int? = nil, networkBytesPerSecond: Double? = nil,
        networkDown: Double? = nil, networkUp: Double? = nil, activeStreams: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.host = host
        self.status = status
        self.cpu = cpu
        self.memory = memory
        self.disk = disk
        self.disks = disks
        self.temperature = temperature
        self.uptime = uptime
        self.lastSeen = lastSeen
        self.kindID = kindID
        self.serverName = serverName
        self.role = role
        self.docker = docker
        self.dockerName = dockerName
        self.joined = joined
        self.pick = pick
        self.load = load
        self.threads = threads
        self.networkBytesPerSecond = networkBytesPerSecond
        self.networkDown = networkDown
        self.networkUp = networkUp
        self.activeStreams = activeStreams
    }
}

/// What a machine source knows about a machine. A media machine (Tracearr) only joins a
/// card, picked like an SSH host's, and never has a card of its own.
public enum MachineRole: String, Hashable, Sendable {
    case metrics, docker, ssh, media
}

/// Which card an SSH host or a media server joins, picked in its server form.
public enum MachinePick: Hashable, Sendable {
    /// The machine whose host is the SSH address's host.
    case automatic
    /// Its own card.
    case none
    case machine(MachineID)

    /// As saved on the server (`ServiceInstance.machine`): nil is automatic, "" is none,
    /// otherwise "<server uuid>/<machine key>".
    public init(saved: String?) {
        guard let saved else { self = .automatic; return }
        guard let id = MachineLinks.id(saved) else { self = .none; return }
        self = .machine(id)
    }

    public var saved: String? {
        switch self {
        case .automatic: nil
        case .none: ""
        case let .machine(id): MachineLinks.key(id)
        }
    }
}

/// Container counts for a card's Docker line.
public struct DockerSummary: Hashable, Sendable {
    public var running: Int
    public var stopped: Int
    /// Running with a failing health check.
    public var unhealthy: Int
    /// Exited with a non-zero code.
    public var failed: Int
    /// Compose projects among the containers, and how many have a running container.
    public var stacks: Int
    public var runningStacks: Int
    /// Disk space the images take, when known.
    public var imagesBytes: Int64?

    public init(running: Int, stopped: Int, unhealthy: Int = 0, failed: Int = 0, stacks: Int = 0, runningStacks: Int = 0, imagesBytes: Int64? = nil) {
        self.running = running
        self.stopped = stopped
        self.unhealthy = unhealthy
        self.failed = failed
        self.stacks = stacks
        self.runningStacks = runningStacks
        self.imagesBytes = imagesBytes
    }

    /// Shown in red with an X.
    public var isTroubled: Bool { unhealthy > 0 || failed > 0 }
}

/// One disk's fill level on a card.
public struct DiskUsage: Hashable, Sendable {
    public let name: String
    /// 0 to 100.
    public let percent: Double
    /// Sizes when the source knows them (Beszel's latest stats), for Home's Storage card.
    public var usedGB: Double?
    public var totalGB: Double?

    public init(name: String, percent: Double, usedGB: Double? = nil, totalGB: Double? = nil) {
        self.name = name
        self.percent = percent
        self.usedGB = usedGB
        self.totalGB = totalGB
    }
}

extension MachineSummary {
    /// The disks a card shows: the chosen ones in the machine's order, or the main disk when
    /// nothing chosen is there any more.
    public func cardDisks(chosen: [String]) -> [DiskUsage] {
        let picked = disks.filter { chosen.contains($0.name) }
        if !picked.isEmpty { return picked }
        return disks.first { $0.name == "Root" }.map { [$0] } ?? Array(disks.prefix(1))
    }
}

/// Which disks each machine's card shows, saved on this device.
public struct CardDiskChoices: RawRepresentable, Hashable, Sendable {
    var byMachine: [String: [String]] = [:]

    public init() {}

    public init?(rawValue: String) {
        guard let saved = try? JSONDecoder().decode([String: [String]].self, from: Data(rawValue.utf8)) else { return nil }
        byMachine = saved
    }

    public var rawValue: String {
        guard let data = try? JSONEncoder().encode(byMachine) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    public func chosen(for id: MachineID) -> [String] { byMachine[Self.key(id)] ?? [] }

    /// Shows or hides a disk on the card. The last shown disk stays.
    public mutating func toggle(_ name: String, for machine: MachineSummary) {
        var shown = machine.cardDisks(chosen: chosen(for: machine.id)).map(\.name)
        if shown.contains(name) {
            guard shown.count > 1 else { return }
            shown.removeAll { $0 == name }
        } else {
            shown.append(name)
        }
        byMachine[Self.key(machine.id)] = machine.disks.map(\.name).filter(shown.contains)
    }

    static func key(_ id: MachineID) -> String { "\(id.server.uuidString)/\(id.key)" }
}

/// A server that knows machines (a Beszel hub). Modules hand one out per enabled server.
public protocol MachineSource: Sendable {
    func machines() async throws(APIError) -> [MachineSummary]
}
