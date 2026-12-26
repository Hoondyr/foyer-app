import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// What a redirected request may carry. `URLSession` copies custom headers such as `X-Api-Key`
/// onto the next request wherever it goes, so a sign-in portal would get the server's key.
public enum RedirectRule {
    /// Headers that say nothing about who is asking; every other one stays with its server.
    private static let harmless: Set<String> = ["accept", "accept-encoding", "accept-language", "content-type", "range", "user-agent"]

    /// The request to send next: `next` as it is on the same server, without its secrets on
    /// another one, or nil (don't follow) when it would take a body, such as a login, there.
    public static func follow(_ next: URLRequest, from original: URLRequest) -> URLRequest? {
        if let from = original.url, let to = next.url, isSameServer(from, to) { return next }
        let method = next.httpMethod?.uppercased() ?? "GET"
        guard method == "GET" || method == "HEAD", next.httpBody == nil, next.httpBodyStream == nil else { return nil }
        var stripped = next
        for name in (next.allHTTPHeaderFields ?? [:]).keys where !harmless.contains(name.lowercased()) {
            stripped.setValue(nil, forHTTPHeaderField: name)
        }
        return stripped
    }

    /// The same scheme, host and port, or the same host's step up from http to https on the
    /// standard ports (a reverse proxy's redirect).
    private static func isSameServer(_ from: URL, _ to: URL) -> Bool {
        guard let host = from.host?.lowercased(), host == to.host?.lowercased(),
              let old = from.scheme?.lowercased(), let new = to.scheme?.lowercased() else { return false }
        let ports = (from.port ?? standardPort(old), to.port ?? standardPort(new))
        if old == new { return ports.0 == ports.1 }
        return old == "http" && new == "https" && ports == (80, 443)
    }

    private static func standardPort(_ scheme: String) -> Int { scheme == "https" || scheme == "wss" ? 443 : 80 }
}

/// Applies `RedirectRule` to a session that has no other delegate.
public final class RedirectGuard: NSObject, URLSessionTaskDelegate, Sendable {
    override public init() { super.init() }

    public func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(RedirectRule.follow(request, from: task.originalRequest ?? request))
    }
}
