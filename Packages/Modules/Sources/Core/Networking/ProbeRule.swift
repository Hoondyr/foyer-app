import Foundation

/// Where a kind answers a reachability check, and what counts as an answer.
public struct ProbeRule: Sendable, Hashable {
    public enum Expect: Sendable, Hashable {
        /// `{"status": "OK"}` (Sonarr, Radarr, Lidarr, Bazarr `ping`).
        case statusOK
        /// `{"code": 200, …}` (PocketBase `api/health`, Beszel).
        case healthCode200
        /// `{"Version": "2.x", …}` (Portainer `api/system/status`).
        case version
        /// Anything that accepts a TCP connection on the address's port (SSH).
        case tcpConnect
    }

    /// Relative to the base URL, for example "ping" or "api/health".
    public let path: String
    public let expect: Expect

    public init(path: String, expect: Expect) {
        self.path = path
        self.expect = expect
    }

    /// The arr `ping`, optionally under a prefix (Bazarr: "api/system").
    public static func arrPing(prefix: String = "") -> ProbeRule {
        ProbeRule(path: prefix.isEmpty ? "ping" : prefix + "/ping", expect: .statusOK)
    }

    /// A TCP connect to the address's host and port.
    public static let tcpConnect = ProbeRule(path: "", expect: .tcpConnect)

    /// The folder the probed file sits in ("" for "ping", "api" for "api/health").
    var directory: String {
        guard let slash = path.lastIndex(of: "/") else { return "" }
        return String(path[..<slash])
    }
}
