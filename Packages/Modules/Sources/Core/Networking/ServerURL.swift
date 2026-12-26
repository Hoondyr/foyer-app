import Foundation

/// Turns what a user types into a usable base URL.
public enum ServerURL {
    /// - Adds `http://` when no scheme is given (`192.168.1.5:8989`, `nas.local`).
    /// - Ensures the path ends with `/` so API paths append under reverse-proxy subpaths.
    public static func normalize(_ input: String) throws(APIError) -> URL {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw .invalidURL(input) }

        // Check before parsing: URL(string: "192.168.1.5:8989") reads "192.168.1.5" as a scheme.
        let hasScheme = trimmed.range(of: "^[A-Za-z][A-Za-z0-9+.-]*://", options: .regularExpression) != nil
        let candidate = hasScheme ? trimmed : "http://" + trimmed

        guard var components = URLComponents(string: candidate),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty
        else { throw .invalidURL(input) }

        components.scheme = scheme
        if !components.percentEncodedPath.hasSuffix("/") {
            components.percentEncodedPath += "/"
        }
        guard let url = components.url else { throw .invalidURL(input) }
        return url
    }
}

extension ServerURL {
    /// A plain `http://` address outside the home network and VPNs, where anyone on the way can
    /// read the key. A name counts as home when it can't be a public one (`nas`, `nas.local`).
    public static func isExposed(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "http", let host = url.host?.lowercased(), !host.isEmpty else { return false }
        let bare = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if bare.contains(":") { return !isHomeIPv6(bare) }
        let numbers = bare.split(separator: ".", omittingEmptySubsequences: false).map { UInt8($0) }
        if numbers.count == 4, let first = numbers[0], let second = numbers[1], numbers[2] != nil, numbers[3] != nil {
            return !isHomeIPv4(first, second)
        }
        return bare.contains(".") && !homeSuffixes.contains { bare.hasSuffix($0) }
    }

    /// Names public DNS never serves, and Tailscale's, which only resolve inside its VPN.
    private static let homeSuffixes = [".local", ".lan", ".home", ".home.arpa", ".internal", ".localdomain", ".localhost", ".ts.net"]

    private static func isHomeIPv4(_ first: UInt8, _ second: UInt8) -> Bool {
        switch (first, second) {
        case (10, _), (127, _), (192, 168), (169, 254): true
        case (172, 16...31): true
        // Carrier-grade NAT, which Tailscale uses for its addresses.
        case (100, 64...127): true
        default: false
        }
    }

    /// Loopback, link-local (fe80::/10) and unique local (fc00::/7) addresses.
    private static func isHomeIPv6(_ host: String) -> Bool {
        if host == "::1" { return true }
        guard let first = host.split(separator: ":", omittingEmptySubsequences: false).first.flatMap({ UInt16($0, radix: 16) }) else { return false }
        return first & 0xFFC0 == 0xFE80 || first & 0xFE00 == 0xFC00
    }

    public enum OptionalAddress: Equatable, Sendable {
        case none
        case valid(URL)
        case invalid
    }

    /// For optional fields such as the fallback address: empty means "no address".
    public static func optional(_ input: String) -> OptionalAddress {
        guard !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .none }
        do { return .valid(try normalize(input)) } catch { return .invalid }
    }
}
