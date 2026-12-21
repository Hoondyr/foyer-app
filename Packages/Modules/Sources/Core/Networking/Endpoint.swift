import Foundation

public enum HTTPMethod: String, Sendable {
    case get = "GET", post = "POST", put = "PUT", delete = "DELETE", patch = "PATCH"
}

/// A response with no meaningful body (or an empty one).
public struct EmptyResponse: Decodable, Sendable, Equatable {
    public init() {}
    public init(from decoder: any Decoder) throws {}
}

/// One API call: method, path relative to the instance base URL, and how to decode the reply.
public struct Endpoint<Response: Sendable>: Sendable {
    public var method: HTTPMethod
    public var path: String
    public var query: [URLQueryItem]
    public var body: (any Encodable & Sendable)?
    public var decode: @Sendable (Data) throws -> Response
    /// Overrides the client's timeout for slow calls such as a release search.
    public var timeout: TimeInterval?
    /// Sent as an `application/x-www-form-urlencoded` body instead of JSON (Bazarr's writes).
    public var form: [URLQueryItem]?
    /// Extra request headers (Beszel's `Authorization` token).
    public var headers: [String: String] = [:]
    /// Error statuses whose body is still the answer (Prowlarr's Test All replies 400 with each
    /// indexer's result when any fails).
    public var acceptedStatuses: Set<Int> = []

    public init(
        method: HTTPMethod,
        path: String,
        query: [URLQueryItem] = [],
        body: (any Encodable & Sendable)? = nil,
        decode: @escaping @Sendable (Data) throws -> Response
    ) {
        self.method = method
        self.path = path
        self.query = query
        self.body = body
        self.decode = decode
    }
}

extension Endpoint where Response: Decodable {
    public static func json(
        _ method: HTTPMethod,
        _ path: String,
        query: [URLQueryItem] = [],
        body: (any Encodable & Sendable)? = nil
    ) -> Endpoint {
        Endpoint(method: method, path: path, query: query, body: body) { data in
            try JSONDecoder.server.decode(Response.self, from: data)
        }
    }
}

extension Endpoint where Response == JSONValue {
    public static func raw(
        _ method: HTTPMethod,
        _ path: String,
        query: [URLQueryItem] = [],
        body: (any Encodable & Sendable)? = nil
    ) -> Endpoint {
        Endpoint(method: method, path: path, query: query, body: body) { data in
            data.isEmpty ? .null : try JSONDecoder.server.decode(JSONValue.self, from: data)
        }
    }
}

extension Endpoint where Response == EmptyResponse {
    public static func empty(
        _ method: HTTPMethod,
        _ path: String,
        query: [URLQueryItem] = [],
        body: (any Encodable & Sendable)? = nil
    ) -> Endpoint {
        Endpoint(method: method, path: path, query: query, body: body) { _ in EmptyResponse() }
    }
}

extension Endpoint where Response == EmptyResponse {
    /// A write whose parameters go in a form body, as Bazarr's web UI sends them.
    public static func form(_ method: HTTPMethod, _ path: String, _ fields: [URLQueryItem], timeout: TimeInterval? = nil) -> Endpoint {
        var endpoint = Endpoint.empty(method, path)
        endpoint.form = fields
        endpoint.timeout = timeout
        return endpoint
    }
}
