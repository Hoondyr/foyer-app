import Core
import Foundation

/// A local image from `images/json`.
public struct DockerImage: Decodable, Hashable, Sendable, Identifiable {
    public let id: String
    /// "repo:tag" names, without Docker's "<none>:<none>".
    public let tags: [String]
    /// The `sha256:…` part of each `RepoDigests` entry: what the registry called this image when pulled.
    public let digests: [String]
    public let created: Date?
    public let size: Int64

    public init(id: String, tags: [String] = [], digests: [String] = [], created: Date? = nil, size: Int64 = 0) {
        self.id = id
        self.tags = tags
        self.digests = digests
        self.created = created
        self.size = size
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        id = try c.decode(String.self, forKey: AnyKey("Id"))
        tags = (c.lenient([String].self, AnyKey("RepoTags")) ?? []).filter { $0 != "<none>:<none>" }
        digests = (c.lenient([String].self, AnyKey("RepoDigests")) ?? []).compactMap { entry in
            entry.split(separator: "@", maxSplits: 1).last.map(String.init).flatMap { $0.hasPrefix("sha256:") ? $0 : nil }
        }
        created = c.lenient(Double.self, AnyKey("Created")).map { Date(timeIntervalSince1970: $0) }
        size = c.lenient(Int64.self, AnyKey("Size")) ?? 0
    }

    /// The id without "sha256:", cut to 12 characters as Docker shows it.
    public var shortID: String { String(id.replacingOccurrences(of: "sha256:", with: "").prefix(12)) }
}

/// A volume from `volumes`.
public struct DockerVolume: Decodable, Hashable, Sendable, Identifiable {
    public let name: String
    public let driver: String
    public let mountpoint: String
    public let created: Date?

    public var id: String { name }

    public init(name: String, driver: String = "local", mountpoint: String = "", created: Date? = nil) {
        self.name = name
        self.driver = driver
        self.mountpoint = mountpoint
        self.created = created
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        name = try c.decode(String.self, forKey: AnyKey("Name"))
        driver = c.lenient(String.self, AnyKey("Driver")) ?? ""
        mountpoint = c.lenient(String.self, AnyKey("Mountpoint")) ?? ""
        created = c.lenient(String.self, AnyKey("CreatedAt")).flatMap(DockerDate.parse)
    }
}

/// A network from `networks`.
public struct DockerNetwork: Decodable, Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let driver: String
    public let scope: String
    public let subnets: [String]

    public init(id: String, name: String, driver: String = "bridge", scope: String = "local", subnets: [String] = []) {
        self.id = id
        self.name = name
        self.driver = driver
        self.scope = scope
        self.subnets = subnets
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        id = try c.decode(String.self, forKey: AnyKey("Id"))
        name = c.lenient(String.self, AnyKey("Name")) ?? id
        driver = c.lenient(String.self, AnyKey("Driver")) ?? ""
        scope = c.lenient(String.self, AnyKey("Scope")) ?? ""
        struct IPAM: Decodable {
            struct Config: Decodable { let Subnet: String? }
            let Config: [Config]?
        }
        subnets = (c.lenient(IPAM.self, AnyKey("IPAM"))?.Config ?? []).compactMap(\.Subnet)
    }

    /// Docker's own networks, which can't be removed.
    public var isBuiltIn: Bool { ["bridge", "host", "none"].contains(name) }
}

/// What a prune removed.
public struct PruneResult: Hashable, Sendable {
    public let count: Int
    public let reclaimed: Int64

    public init(count: Int, reclaimed: Int64) {
        self.count = count
        self.reclaimed = reclaimed
    }
}

public enum ImageReference {
    /// Splits "name:tag" the way Docker does: a colon after the last "/" starts the tag,
    /// so a registry port ("host:5000/x") isn't one. No tag means "latest"; a digest
    /// reference ("x@sha256:…") has no tag.
    public static func split(_ reference: String) -> (name: String, tag: String) {
        if let at = reference.firstIndex(of: "@") { return (String(reference[..<at]), "") }
        let slash = reference.lastIndex(of: "/")
        if let colon = reference.lastIndex(of: ":"), slash.map({ colon > $0 }) ?? true {
            return (String(reference[..<colon]), String(reference[reference.index(after: colon)...]))
        }
        return (reference, "latest")
    }
}

/// Docker's progress streams (image pulls): one JSON object per line.
public enum DockerStream {
    /// The first error Docker put in the stream, if any.
    public static func error(in data: Data) -> String? {
        for line in data.split(separator: UInt8(ascii: "\n")) {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any] else { continue }
            if let detail = object["errorDetail"] as? [String: Any], let message = detail["message"] as? String { return message }
            if let message = object["error"] as? String { return message }
        }
        return nil
    }
}
