import Foundation

/// An SSH server's address, saved as `ssh://user@host:port` in `ServiceInstance.baseURL`.
public enum SSHAddress {
    /// From the form: a host, `host:port` or `ssh://host:port`, and a username. Nil when the host
    /// or username is missing or the port isn't a number from 1 to 65535.
    public static func url(address: String, username: String, defaultPort: Int = 22) -> URL? {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !user.isEmpty else { return nil }
        if let range = text.range(of: "^[A-Za-z][A-Za-z0-9+.-]*://", options: .regularExpression) {
            guard text[range].lowercased() == "ssh://" else { return nil }
            text.removeSubrange(range)
        }
        if let at = text.lastIndex(of: "@") { text = String(text[text.index(after: at)...]) }
        while text.hasSuffix("/") { text.removeLast() }
        guard var components = URLComponents(string: "ssh://" + text), let host = components.host, !host.isEmpty,
              components.path.isEmpty, components.query == nil else { return nil }
        let port = components.port ?? defaultPort
        guard (1...65535).contains(port) else { return nil }
        components.user = user
        components.port = port
        return components.url
    }

    public struct Parts: Hashable, Sendable {
        public let username: String
        public let host: String
        public let port: Int
    }

    public static func parts(of url: URL, defaultPort: Int = 22) -> Parts? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false), let host = components.host, !host.isEmpty else { return nil }
        return Parts(username: components.user ?? "", host: host, port: components.port ?? defaultPort)
    }

    /// What the form's address field shows for a saved URL: `host` or `host:port`.
    public static func formAddress(_ url: URL, defaultPort: Int = 22) -> String {
        guard let parts = parts(of: url, defaultPort: defaultPort) else { return url.absoluteString }
        let host = parts.host.contains(":") ? "[\(parts.host)]" : parts.host
        return parts.port == defaultPort ? host : "\(host):\(parts.port)"
    }
}
