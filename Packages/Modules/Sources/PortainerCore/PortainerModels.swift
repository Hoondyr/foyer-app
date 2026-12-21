import Core
import Foundation

// Portainer environments and the Docker Engine API answers Portainer passes through.
// Every field is lenient, so a newer Docker or an odd container never breaks a whole list.

extension KeyedDecodingContainer {
    /// The value, or nil when it's missing, null or of another type.
    func lenient<T: Decodable>(_ type: T.Type, _ key: Key) -> T? {
        (try? decodeIfPresent(type, forKey: key)) ?? nil
    }
}

/// Keys for Docker's capitalised JSON.
struct AnyKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init(_ string: String) { stringValue = string }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

/// A Portainer environment (an "endpoint"): one Docker host.
public struct PortainerEnvironment: Decodable, Hashable, Sendable, Identifiable {
    public let id: Int
    public let name: String
    /// 1 Docker API, 2 agent; others are filtered out by the request.
    public let type: Int
    public let url: String?
    public let publicURL: String?
    public let status: MachineStatus

    public init(id: Int, name: String, type: Int = 1, url: String? = nil, publicURL: String? = nil, status: MachineStatus = .up) {
        self.id = id
        self.name = name
        self.type = type
        self.url = url
        self.publicURL = publicURL
        self.status = status
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        id = try c.decode(Int.self, forKey: AnyKey("Id"))
        name = c.lenient(String.self, AnyKey("Name")) ?? "Environment \(id)"
        type = c.lenient(Int.self, AnyKey("Type")) ?? 1
        url = c.lenient(String.self, AnyKey("URL"))
        publicURL = c.lenient(String.self, AnyKey("PublicURL"))
        switch c.lenient(Int.self, AnyKey("Status")) {
        case 1: status = .up
        case 2: status = .down
        default: status = .unknown
        }
    }

    /// The host part of the environment's address ("192.168.50.50" from "tcp://192.168.50.50:9001"),
    /// or nil for a local socket.
    public var host: String? {
        for candidate in [publicURL, url] {
            guard var text = candidate?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { continue }
            if text.hasPrefix("unix:") || text.hasPrefix("npipe:") { continue }
            if !text.contains("://") { text = "tcp://" + text }
            if let host = URLComponents(string: text)?.host, !host.isEmpty { return host }
        }
        return nil
    }
}

/// A container's state as Docker reports it.
public enum ContainerState: String, Sendable, Hashable, LenientEnum {
    case running, exited, paused, restarting, created, dead, removing, unknown

    public var isRunning: Bool { self == .running || self == .restarting || self == .paused }
}

public enum ContainerHealth: String, Sendable, Hashable {
    case healthy, unhealthy, starting
}

/// A published port.
public struct PortMapping: Hashable, Sendable {
    public let privatePort: Int
    public let publicPort: Int?
    public let type: String

    public init(privatePort: Int, publicPort: Int?, type: String = "tcp") {
        self.privatePort = privatePort
        self.publicPort = publicPort
        self.type = type
    }

    public var title: String {
        if let publicPort { return "\(publicPort) → \(privatePort)/\(type)" }
        return "\(privatePort)/\(type)"
    }
}

/// One container from `containers/json?all=1`.
public struct DockerContainer: Decodable, Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let image: String
    public let state: ContainerState
    /// Docker's own words, such as "Up 3 days (healthy)" or "Exited (1) 2 hours ago".
    public let status: String
    public let created: Date?
    /// The Compose project (`com.docker.compose.project`), Portainer's stack name for its stacks.
    public let stack: String?
    public let ports: [PortMapping]
    public let labels: [String: String]
    /// The local image's id (`sha256:…`).
    public let imageID: String
    /// Names of the Docker volumes it mounts.
    public let volumes: [String]
    /// Names of the networks it's on.
    public let networks: [String]

    public init(id: String, name: String, image: String = "", state: ContainerState, status: String = "", created: Date? = nil,
                stack: String? = nil, ports: [PortMapping] = [], labels: [String: String] = [:],
                imageID: String = "", volumes: [String] = [], networks: [String] = []) {
        self.id = id
        self.name = name
        self.image = image
        self.state = state
        self.status = status
        self.created = created
        self.stack = stack
        self.ports = ports
        self.labels = labels
        self.imageID = imageID
        self.volumes = volumes
        self.networks = networks
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        id = try c.decode(String.self, forKey: AnyKey("Id"))
        let names = c.lenient([String].self, AnyKey("Names")) ?? []
        name = names.first.map { $0.hasPrefix("/") ? String($0.dropFirst()) : $0 } ?? String(id.prefix(12))
        image = c.lenient(String.self, AnyKey("Image")) ?? ""
        state = c.lenient(ContainerState.self, AnyKey("State")) ?? .unknown
        status = c.lenient(String.self, AnyKey("Status")) ?? ""
        created = c.lenient(Double.self, AnyKey("Created")).map { Date(timeIntervalSince1970: $0) }
        labels = c.lenient([String: String].self, AnyKey("Labels")) ?? [:]
        stack = labels["com.docker.compose.project"]
        imageID = c.lenient(String.self, AnyKey("ImageID")) ?? ""
        struct Mount: Decodable { let `Type`: String?; let Name: String? }
        volumes = (c.lenient([Mount].self, AnyKey("Mounts")) ?? []).compactMap { $0.`Type` == "volume" ? $0.Name : nil }
        struct Settings: Decodable { let Networks: [String: JSONValue]? }
        networks = (c.lenient(Settings.self, AnyKey("NetworkSettings"))?.Networks?.keys).map { $0.sorted() } ?? []
        struct Port: Decodable {
            let PrivatePort: Int?
            let PublicPort: Int?
            let `Type`: String?
        }
        // Docker lists a published port once for IPv4 and once for IPv6.
        var seen = Set<PortMapping>()
        ports = (c.lenient([Port].self, AnyKey("Ports")) ?? []).compactMap { port in
            guard let privatePort = port.PrivatePort else { return nil }
            let mapping = PortMapping(privatePort: privatePort, publicPort: port.PublicPort, type: port.`Type` ?? "tcp")
            return seen.insert(mapping).inserted ? mapping : nil
        }
    }

    /// From the status text: "(healthy)", "(unhealthy)" or "(health: starting)".
    public var health: ContainerHealth? {
        if status.contains("(unhealthy)") { return .unhealthy }
        if status.contains("(healthy)") { return .healthy }
        if status.contains("health: starting") { return .starting }
        return nil
    }

    /// The exit code in "Exited (1) 2 hours ago".
    public var exitCode: Int? {
        guard state == .exited, let open = status.firstIndex(of: "("), let close = status.firstIndex(of: ")"), open < close else { return nil }
        return Int(status[status.index(after: open)..<close])
    }

    /// Exited with an error.
    public var failed: Bool { (exitCode ?? 0) != 0 }
}

/// A container's settings and state from `containers/{id}/json`.
public struct ContainerDetails: Decodable, Hashable, Sendable {
    public struct Variable: Hashable, Sendable {
        public let name: String
        public let value: String
    }

    public struct Mount: Hashable, Sendable {
        public let type: String
        /// The volume name, or the host path for a bind mount.
        public let source: String
        public let destination: String
        public let readOnly: Bool
    }

    public struct Network: Hashable, Sendable {
        public let name: String
        public let ipAddress: String?
        public let gateway: String?
        public let macAddress: String?
    }

    public let id: String
    public let name: String
    public let image: String
    public let state: ContainerState
    public let health: ContainerHealth?
    public let exitCode: Int?
    public let created: Date?
    public let startedAt: Date?
    public let finishedAt: Date?
    public let restartPolicy: String?
    public let restartCount: Int
    public let command: String?
    /// In the container's own order.
    public let environment: [Variable]
    /// Sorted by name.
    public let labels: [Variable]
    public let mounts: [Mount]
    public let networks: [Network]
    public let ports: [PortMapping]

    public var stack: String? { labels.first { $0.name == "com.docker.compose.project" }?.value }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        id = try c.decode(String.self, forKey: AnyKey("Id"))
        let rawName = c.lenient(String.self, AnyKey("Name")) ?? ""
        name = rawName.hasPrefix("/") ? String(rawName.dropFirst()) : rawName
        created = c.lenient(String.self, AnyKey("Created")).flatMap(DockerDate.parse)
        restartCount = c.lenient(Int.self, AnyKey("RestartCount")) ?? 0

        struct State: Decodable {
            let Status: String?
            let ExitCode: Int?
            let StartedAt: String?
            let FinishedAt: String?
            struct HealthInfo: Decodable { let Status: String? }
            let Health: HealthInfo?
        }
        let state = c.lenient(State.self, AnyKey("State"))
        self.state = state?.Status.flatMap { ContainerState(rawValue: $0) } ?? .unknown
        health = state?.Health?.Status.flatMap { ContainerHealth(rawValue: $0) }
        exitCode = state?.ExitCode
        startedAt = state?.StartedAt.flatMap(DockerDate.parse)
        finishedAt = state?.FinishedAt.flatMap(DockerDate.parse)

        struct HostConfig: Decodable {
            struct Policy: Decodable { let Name: String? }
            let RestartPolicy: Policy?
        }
        let policy = c.lenient(HostConfig.self, AnyKey("HostConfig"))?.RestartPolicy?.Name
        restartPolicy = (policy?.isEmpty ?? true) ? nil : policy

        struct Config: Decodable {
            let Image: String?
            let Env: [String]?
            let Cmd: [String]?
            let Labels: [String: String]?
        }
        let config = c.lenient(Config.self, AnyKey("Config"))
        image = config?.Image ?? c.lenient(String.self, AnyKey("Image")) ?? ""
        command = config?.Cmd.map { $0.joined(separator: " ") }
        environment = (config?.Env ?? []).map { entry in
            guard let equals = entry.firstIndex(of: "=") else { return Variable(name: entry, value: "") }
            return Variable(name: String(entry[..<equals]), value: String(entry[entry.index(after: equals)...]))
        }
        labels = (config?.Labels ?? [:]).map { Variable(name: $0.key, value: $0.value) }.sorted { $0.name < $1.name }

        struct RawMount: Decodable {
            let `Type`: String?
            let Name: String?
            let Source: String?
            let Destination: String?
            let RW: Bool?
        }
        mounts = (c.lenient([RawMount].self, AnyKey("Mounts")) ?? []).map { mount in
            Mount(
                type: mount.`Type` ?? "bind",
                source: (mount.`Type` == "volume" ? mount.Name : nil) ?? mount.Source ?? "",
                destination: mount.Destination ?? "",
                readOnly: !(mount.RW ?? true)
            )
        }

        struct NetworkSettings: Decodable {
            struct Binding: Decodable { let HostPort: String? }
            struct Attachment: Decodable {
                let IPAddress: String?
                let Gateway: String?
                let MacAddress: String?
            }
            let Ports: [String: [Binding]?]?
            let Networks: [String: Attachment]?
        }
        let settings = c.lenient(NetworkSettings.self, AnyKey("NetworkSettings"))
        networks = (settings?.Networks ?? [:]).map { name, attachment in
            Network(
                name: name,
                ipAddress: attachment.IPAddress.flatMap { $0.isEmpty ? nil : $0 },
                gateway: attachment.Gateway.flatMap { $0.isEmpty ? nil : $0 },
                macAddress: attachment.MacAddress.flatMap { $0.isEmpty ? nil : $0 }
            )
        }
        .sorted { $0.name < $1.name }
        var ports: [PortMapping] = []
        for (key, bindings) in settings?.Ports ?? [:] {
            let parts = key.split(separator: "/")
            guard let privatePort = parts.first.flatMap({ Int($0) }) else { continue }
            let type = parts.count > 1 ? String(parts[1]) : "tcp"
            let published = Set((bindings ?? []).compactMap { $0.HostPort.flatMap(Int.init) })
            if published.isEmpty {
                ports.append(PortMapping(privatePort: privatePort, publicPort: nil, type: type))
            } else {
                ports += published.sorted().map { PortMapping(privatePort: privatePort, publicPort: $0, type: type) }
            }
        }
        self.ports = ports.sorted { ($0.privatePort, $0.publicPort ?? 0) < ($1.privatePort, $1.publicPort ?? 0) }
    }
}

/// Docker's RFC 3339 times with up to nine fractional digits. "0001-01-01T00:00:00Z" means never.
enum DockerDate {
    static func parse(_ text: String) -> Date? {
        guard !text.hasPrefix("0001-") else { return nil }
        // Drop the fraction: ISO8601DateFormatter reads at most milliseconds reliably.
        var trimmed = text
        if let dot = text.firstIndex(of: ".") {
            let rest = text[text.index(after: dot)...]
            let zone = rest.firstIndex { !$0.isNumber } ?? rest.endIndex
            trimmed = String(text[..<dot]) + String(rest[zone...])
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: trimmed)
    }
}

/// One container action from the list or the container screen.
public enum ContainerAction: String, Sendable, Hashable, CaseIterable {
    case start, stop, restart, kill, pause, resume

    /// The Docker API path segment.
    var path: String { self == .resume ? "unpause" : rawValue }

    public var title: String {
        switch self {
        case .start: "Start"
        case .stop: "Stop"
        case .restart: "Restart"
        case .kill: "Kill"
        case .pause: "Pause"
        case .resume: "Resume"
        }
    }
}

/// How much of a log to fetch.
public enum LogTail: Hashable, Sendable {
    case last(Int)
    case all

    var query: String {
        switch self {
        case let .last(count): String(count)
        case .all: "all"
        }
    }
}

/// One log line. `time` is Docker's own timestamp text, kept for `since`.
public struct LogLine: Hashable, Sendable {
    public enum Stream: Hashable, Sendable { case stdout, stderr }

    public let time: String?
    public let text: String
    public let stream: Stream

    public init(time: String?, text: String, stream: Stream = .stdout) {
        self.time = time
        self.text = text
        self.stream = stream
    }
}
