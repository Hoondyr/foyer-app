import Foundation

/// Trust on first connect: the SHA256 fingerprint the user accepted, per `host:port`.
public struct HostKeyTrust {
    public enum Verdict: Hashable, Sendable {
        case trusted, unknown
        /// A different key than the one accepted before: never connect without asking.
        case changed(old: String)
    }

    static let defaultsKey = "ssh.knownHosts"
    let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    static func name(host: String, port: Int) -> String { "\(host.lowercased()):\(port)" }

    private var known: [String: String] { defaults.dictionary(forKey: Self.defaultsKey) as? [String: String] ?? [:] }

    public func check(host: String, port: Int, fingerprint: String) -> Verdict {
        guard let saved = known[Self.name(host: host, port: port)] else { return .unknown }
        return saved == fingerprint ? .trusted : .changed(old: saved)
    }

    public func accept(host: String, port: Int, fingerprint: String) {
        var known = known
        known[Self.name(host: host, port: port)] = fingerprint
        defaults.set(known, forKey: Self.defaultsKey)
    }

    public func forget(host: String, port: Int) {
        var known = known
        known[Self.name(host: host, port: port)] = nil
        defaults.set(known, forKey: Self.defaultsKey)
    }
}
