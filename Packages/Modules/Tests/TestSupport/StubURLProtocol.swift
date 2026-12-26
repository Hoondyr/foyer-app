import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Serves canned responses to URLSessions built with `StubURLProtocol.session()`.
/// Handlers are keyed by host so tests can run in parallel: give each test its own host.
public final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    public enum Reply: Sendable {
        case response(status: Int, body: Data, headers: [String: String] = [:])
        case failure(URLError)
        /// A 302 whose next request carries everything the first one had.
        case redirect(to: URL)
    }

    public typealias Handler = @Sendable (URLRequest) -> Reply

    private static let lock = NSLock()
    nonisolated(unsafe) private static var handlers: [String: Handler] = [:]
    nonisolated(unsafe) private static var requests: [String: [URLRequest]] = [:]

    public static func register(host: String, handler: @escaping Handler) {
        lock.withLock { handlers[host] = handler; requests[host] = [] }
    }

    public static func requests(for host: String) -> [URLRequest] {
        lock.withLock { requests[host] ?? [] }
    }

    public static func session(delegate: (any URLSessionDelegate)? = nil) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }

    override public class func canInit(with request: URLRequest) -> Bool { true }
    override public class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override public func startLoading() {
        let host = request.url?.host ?? ""
        var recorded = request
        if recorded.httpBody == nil, let stream = request.httpBodyStream {
            recorded.httpBody = Self.readAll(stream)
        }
        let handler: Handler? = Self.lock.withLock {
            Self.requests[host, default: []].append(recorded)
            return Self.handlers[host]
        }
        guard let handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }
        switch handler(recorded) {
        case let .response(status, body, headers):
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        case let .failure(error):
            client?.urlProtocol(self, didFailWithError: error)
        case let .redirect(target):
            var next = request
            next.url = target
            let response = HTTPURLResponse(url: request.url!, statusCode: 302, httpVersion: "HTTP/1.1", headerFields: ["Location": target.absoluteString])!
            client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: response)
        }
    }

    override public func stopLoading() {}

    private static func readAll(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data
    }
}

/// A unique host per test, so stub handlers never collide.
public func uniqueHost() -> String { "t\(UUID().uuidString.prefix(8).lowercased()).test" }

/// Loads a JSON fixture from a test bundle.
public func fixture(_ name: String, in bundle: Bundle) throws -> Data {
    guard let url = bundle.url(forResource: name, withExtension: "json", subdirectory: "Fixtures") else {
        throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: "Fixtures/\(name).json"])
    }
    return try Data(contentsOf: url)
}

extension StubURLProtocol {
    /// Serves replies keyed by "METHOD /path" (query ignored); anything else gets a 404.
    public static func route(host: String, _ routes: [String: Reply]) {
        register(host: host) { request in
            let key = "\(request.httpMethod ?? "GET") \(request.url?.path ?? "")"
            return routes[key] ?? .response(status: 404, body: Data())
        }
    }

    /// The JSON body of the last request matching "METHOD /path".
    public static func lastBody(host: String, _ key: String) -> Data? {
        requests(for: host).last { "\($0.httpMethod ?? "GET") \($0.url?.path ?? "")" == key }?.httpBody
    }
}

extension StubURLProtocol.Reply {
    public static func json(_ data: Data, status: Int = 200) -> Self { .response(status: status, body: data) }
}
