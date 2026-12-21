import Foundation

/// Hand links between a metrics machine (Beszel) and a Docker machine (a Portainer
/// environment), saved on this device. They win over the automatic match.
public struct MachineLinks: RawRepresentable, Hashable, Sendable {
    public enum Link: Hashable, Sendable {
        case automatic
        /// The user chose None: no Docker machine joins this card.
        case unlinked
        case docker(MachineID)
    }

    /// Metrics machine key → Docker machine key, "" for None.
    var byMachine: [String: String] = [:]

    public init() {}

    public init?(rawValue: String) {
        guard let saved = try? JSONDecoder().decode([String: String].self, from: Data(rawValue.utf8)) else { return nil }
        byMachine = saved
    }

    public var rawValue: String {
        guard let data = try? JSONEncoder().encode(byMachine) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    /// Links `docker` to `metrics`; nil means None. Use `clear` to go back to automatic.
    public mutating func link(_ docker: MachineID?, to metrics: MachineID) {
        byMachine[Self.key(metrics)] = docker.map(Self.key) ?? ""
    }

    public mutating func clear(_ metrics: MachineID) {
        byMachine[Self.key(metrics)] = nil
    }

    /// Sets any kind of link, for a picker bound to `linked(for:)`.
    public mutating func set(_ link: Link, for metrics: MachineID) {
        switch link {
        case .automatic: clear(metrics)
        case .unlinked: self.link(nil, to: metrics)
        case let .docker(id): self.link(id, to: metrics)
        }
    }

    public func linked(for metrics: MachineID) -> Link {
        guard let saved = byMachine[Self.key(metrics)] else { return .automatic }
        guard let id = Self.id(saved) else { return .unlinked }
        return .docker(id)
    }

    static func key(_ id: MachineID) -> String { "\(id.server.uuidString)/\(id.key)" }

    static func id(_ key: String) -> MachineID? {
        guard let slash = key.firstIndex(of: "/"), let server = UUID(uuidString: String(key[..<slash])) else { return nil }
        return MachineID(server: server, key: String(key[key.index(after: slash)...]))
    }
}

/// Puts each Docker machine on its metrics machine's card, and each SSH host and media server
/// on its picked card.
public enum MachineMerge {
    /// Hand links first; then, for the rest, a Docker machine joins the first free metrics machine
    /// with the same name (case-insensitive), then the same host, then whose name or host is the
    /// Docker host's name. One Docker machine per card; the others keep their own cards.
    public static func merge(_ machines: [MachineSummary], links: MachineLinks) -> [MachineSummary] {
        var cards = machines.filter { $0.role == .metrics }
        let dockers = machines.filter { $0.role == .docker }.sorted { a, b in
            let order = a.name.localizedCaseInsensitiveCompare(b.name)
            return order == .orderedSame ? a.id.key < b.id.key : order == .orderedAscending
        }
        var taken = Set<MachineID>()
        var handLinked = Set<Int>()

        func join(_ index: Int, _ docker: MachineSummary) {
            cards[index].docker = docker.docker
            cards[index].joined.append(docker)
            taken.insert(docker.id)
        }

        for index in cards.indices {
            switch links.linked(for: cards[index].id) {
            case .automatic:
                continue
            case .unlinked:
                handLinked.insert(index)
            case let .docker(id):
                handLinked.insert(index)
                if let docker = dockers.first(where: { $0.id == id }), !taken.contains(id) { join(index, docker) }
            }
        }

        func same(_ a: String?, _ b: String?) -> Bool {
            guard let a, let b, !a.isEmpty else { return false }
            return a.caseInsensitiveCompare(b) == .orderedSame
        }

        for docker in dockers where !taken.contains(docker.id) {
            let free = cards.indices.filter { !handLinked.contains($0) && cards[$0].joined.isEmpty }
            let pick = free.first { same(cards[$0].name, docker.name) }
                ?? free.first { same(cards[$0].host, docker.host) }
                ?? free.first { same(docker.dockerName, cards[$0].name) || same(docker.dockerName, cards[$0].host) }
            if let pick { join(pick, docker) }
        }

        var all = cards + dockers.filter { !taken.contains($0.id) }
        for ssh in machines.filter({ $0.role == .ssh }) {
            let target: Int? = switch ssh.pick {
            case .none: nil
            case let .machine(id): all.firstIndex { $0.id == id || $0.joined.contains { $0.id == id } }
            case .automatic: all.firstIndex { $0.role == .metrics && same($0.host, ssh.host) }
                ?? all.firstIndex { $0.role != .ssh && same($0.host, ssh.host) }
            }
            if let target {
                all[target].joined.append(ssh)
            } else {
                all.append(ssh)
            }
        }
        // A media server (Tracearr) joins a card the same way, after the SSH hosts so it can join a
        // card that is only an SSH host. With no card to join it is left out: Home's own cards
        // already show it.
        for media in machines.filter({ $0.role == .media }) {
            let target: Int? = switch media.pick {
            case .none: nil
            case let .machine(id): all.firstIndex { $0.id == id || $0.joined.contains { $0.id == id } }
            case .automatic: all.firstIndex { $0.role == .metrics && same($0.host, media.host) }
                ?? all.firstIndex { same($0.host, media.host) }
            }
            if let target { all[target].joined.append(media) }
        }
        return MachinesModel.sorted(all)
    }
}
