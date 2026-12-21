import Core
import Foundation

/// How Portainer deployed a stack.
public enum StackType: Sendable, Hashable {
    case swarm, compose, kubernetes, unknown

    init(code: Int) {
        switch code {
        case 1: self = .swarm
        case 2: self = .compose
        case 3: self = .kubernetes
        default: self = .unknown
        }
    }
}

/// Whether a stack's containers are up, as Portainer records it.
public enum StackStatus: Sendable, Hashable {
    case active, inactive, unknown

    init(code: Int) {
        switch code {
        case 1: self = .active
        case 2: self = .inactive
        default: self = .unknown
        }
    }
}

/// One of a stack's environment variables (Portainer's `{name, value}` pair).
public struct StackVariable: Codable, Hashable, Sendable {
    public var name: String
    public var value: String

    public init(name: String, value: String) {
        self.name = name
        self.value = value
    }
}

/// Where a Git stack's compose file comes from.
public struct StackGit: Hashable, Sendable {
    public let url: String
    /// The branch or tag, such as `refs/heads/main`.
    public let reference: String
    public let path: String
    /// The saved Git user name, sent back so Portainer 2.27 uses its saved password.
    public let username: String?

    public init(url: String, reference: String, path: String, username: String? = nil) {
        self.url = url
        self.reference = reference
        self.path = path
        self.username = username
    }
}

/// Options for a deploy: pull the images again, and remove services the file no longer has.
public struct StackDeployOptions: Hashable, Sendable {
    public var repull: Bool
    public var prune: Bool

    public init(repull: Bool = false, prune: Bool = false) {
        self.repull = repull
        self.prune = prune
    }
}

/// A stack Portainer manages.
public struct PortainerStack: Decodable, Sendable, Identifiable, Hashable {
    public let id: Int
    public let name: String
    public let type: StackType
    public let endpointID: Int
    public let status: StackStatus
    public let variables: [StackVariable]
    /// Portainer sent an Env that isn't a list of name and value pairs. `variables` is then
    /// empty, so anything that sends the variables back (Redeploy, Edit) must not run, or it
    /// would wipe the stack's real variables.
    public let variablesUnreadable: Bool
    public let git: StackGit?
    /// The stack's own "prune services" setting, sent back unchanged unless the user changes it.
    public let prune: Bool
    public let created: Date?
    public let updated: Date?

    public var isGit: Bool { git != nil }

    public init(id: Int, name: String, type: StackType = .compose, endpointID: Int, status: StackStatus = .active,
                variables: [StackVariable] = [], variablesUnreadable: Bool = false, git: StackGit? = nil, prune: Bool = false,
                created: Date? = nil, updated: Date? = nil) {
        self.id = id
        self.name = name
        self.type = type
        self.endpointID = endpointID
        self.status = status
        self.variables = variables
        self.variablesUnreadable = variablesUnreadable
        self.git = git
        self.prune = prune
        self.created = created
        self.updated = updated
    }

    private enum Keys: String, CodingKey {
        case Id, Name, kind = "Type", EndpointId, Status, Env, GitConfig, Option, CreationDate, UpdateDate
    }

    private struct GitConfig: Decodable {
        struct Authentication: Decodable { let Username: String? }
        let URL: String?
        let ReferenceName: String?
        let ConfigFilePath: String?
        let Authentication: Authentication?
    }

    private struct Option: Decodable {
        let Prune: Bool?
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        id = try c.decode(Int.self, forKey: .Id)
        name = try c.decode(String.self, forKey: .Name)
        type = StackType(code: try c.decodeIfPresent(Int.self, forKey: .kind) ?? 0)
        endpointID = try c.decodeIfPresent(Int.self, forKey: .EndpointId) ?? 0
        status = StackStatus(code: try c.decodeIfPresent(Int.self, forKey: .Status) ?? 0)
        do {
            variables = try c.decodeIfPresent([StackVariable].self, forKey: .Env) ?? []
            variablesUnreadable = false
        } catch {
            variables = []
            variablesUnreadable = true
        }
        if let config = try? c.decodeIfPresent(GitConfig.self, forKey: .GitConfig), let url = config.URL, !url.isEmpty {
            let username = config.Authentication?.Username.flatMap { $0.isEmpty ? nil : $0 }
            git = StackGit(url: url, reference: config.ReferenceName ?? "", path: config.ConfigFilePath ?? "", username: username)
        } else {
            git = nil
        }
        prune = (try? c.decodeIfPresent(Option.self, forKey: .Option))?.Prune ?? false
        created = Self.date(try? c.decodeIfPresent(Int64.self, forKey: .CreationDate))
        updated = Self.date(try? c.decodeIfPresent(Int64.self, forKey: .UpdateDate))
    }

    private static func date(_ seconds: Int64?) -> Date? {
        guard let seconds, seconds > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(seconds))
    }
}
