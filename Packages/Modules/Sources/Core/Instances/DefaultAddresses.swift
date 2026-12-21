import Foundation

/// Host addresses the user sets once; new services start with them plus their default port.
public struct DefaultAddresses: Codable, Equatable, Sendable {
    public var main: String
    public var fallback: String

    public init(main: String, fallback: String) {
        self.main = main
        self.fallback = fallback
    }

    private static let key = "defaultAddresses.v1"

    public static func load(from defaults: UserDefaults) -> DefaultAddresses {
        guard let data = defaults.data(forKey: key), let value = try? JSONDecoder().decode(Self.self, from: data) else {
            return DefaultAddresses(main: "", fallback: "")
        }
        return value
    }

    public func save(to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }

    /// "http://192.168.1.5" + 8989 → "http://192.168.1.5:8989". An address that already has
    /// a port or a path is left as typed (minus a trailing slash).
    public static func prefill(_ host: String, port: Int?) -> String {
        var text = host.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        guard !text.isEmpty, let port else { return text }
        let schemeEnd = text.range(of: "://")?.upperBound ?? text.startIndex
        let authority = text[schemeEnd...]
        if authority.contains("/") { return text }
        let hostPart = authority.hasPrefix("[") ? String(authority.split(separator: "]").last ?? "") : String(authority)
        if hostPart.contains(":") { return text }
        return "\(text):\(port)"
    }
}
