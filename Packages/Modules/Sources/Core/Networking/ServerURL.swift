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
