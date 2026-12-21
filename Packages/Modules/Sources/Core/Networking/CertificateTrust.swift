import Foundation

/// Certificates the user chose to trust (a self-signed Portainer, say), one per host and port,
/// as SHA-256 fingerprints of the server's own certificate.
public struct CertificatePins: RawRepresentable, Hashable, Sendable {
    var byHost: [String: String] = [:]

    public init() {}

    public init?(rawValue: String) {
        guard let saved = try? JSONDecoder().decode([String: String].self, from: Data(rawValue.utf8)) else { return nil }
        byHost = saved
    }

    public var rawValue: String {
        guard let data = try? JSONEncoder().encode(byHost) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    public func pin(for hostKey: String) -> String? { byHost[hostKey] }

    public mutating func trust(_ fingerprint: String, for hostKey: String) { byHost[hostKey] = fingerprint }

    public mutating func forget(_ hostKey: String) { byHost[hostKey] = nil }

    /// "host:port", with the scheme's default port when the URL has none.
    public static func hostKey(for url: URL) -> String? {
        guard let host = url.host(percentEncoded: false)?.lowercased(), !host.isEmpty else { return nil }
        let port = url.port ?? (url.scheme?.lowercased() == "http" ? 80 : 443)
        return "\(host):\(port)"
    }

    public static func hostKey(host: String, port: Int) -> String { "\(host.lowercased()):\(port)" }
}

/// What to do with a server's certificate.
public enum TrustDecision: Hashable, Sendable {
    /// The system's own check (passes for real certificates, fails for unknown ones).
    case useDefault
    /// The user pinned exactly this certificate.
    case trust

    /// A pin only ever adds trust, and only for the same certificate: a changed one fails.
    public static func decide(systemTrusts: Bool, fingerprint: String?, pinned: String?) -> TrustDecision {
        guard !systemTrusts, let fingerprint, let pinned, fingerprint == pinned else { return .useDefault }
        return .trust
    }
}

public enum CertificateFingerprint {
    /// "AB:01:FF…", as browsers show SHA-256 fingerprints.
    public static func format(_ bytes: some Sequence<UInt8>) -> String {
        bytes.map { String(format: "%02X", $0) }.joined(separator: ":")
    }
}

/// The app's pins, saved in UserDefaults (fingerprints aren't secrets), plus the last
/// certificate each untrusted server showed, so the server form can offer to trust it.
public final class CertificateTrustStore: @unchecked Sendable {
    public static let shared = CertificateTrustStore(defaults: .standard)

    private let lock = NSLock()
    private let defaults: UserDefaults
    private var seen: [String: String] = [:]
    static let key = "certificatePins"

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    private var pins: CertificatePins {
        get { defaults.string(forKey: Self.key).flatMap(CertificatePins.init(rawValue:)) ?? CertificatePins() }
        set { defaults.set(newValue.rawValue, forKey: Self.key) }
    }

    public func pin(for hostKey: String) -> String? { lock.withLock { pins.pin(for: hostKey) } }

    public func trust(_ fingerprint: String, for hostKey: String) { lock.withLock { pins.trust(fingerprint, for: hostKey) } }

    public func forget(_ hostKey: String) { lock.withLock { pins.forget(hostKey) } }

    public func seen(for hostKey: String) -> String? { lock.withLock { seen[hostKey] } }

    public func noteSeen(_ fingerprint: String, for hostKey: String) { lock.withLock { seen[hostKey] = fingerprint } }
}
