import Foundation

/// Every failure the networking layer can report, with a message fit to show the user.
public enum APIError: Error, Hashable, Sendable {
    case invalidURL(String)
    case missingAPIKey
    case unauthorized
    case notFound
    case server(status: Int, message: String?)
    case unreachable(String)
    case timedOut
    case decoding(String)
    case encoding(String)
    case cancelled
    /// The server's certificate isn't trusted; `host` is its "host:port" key for pinning.
    case untrustedCertificate(host: String)

    public var userMessage: String {
        switch self {
        case .invalidURL: "That doesn't look like a valid server address"
        case .missingAPIKey: "No API key saved"
        case .unauthorized: "API key rejected"
        case .notFound: "Not found on the server"
        case let .server(status, message): message ?? "Server error (\(status))"
        case .unreachable: "Can't reach server"
        case .timedOut: "The server took too long to respond"
        case .decoding: "Unexpected response from the server"
        case .encoding: "Couldn't prepare the request"
        case .cancelled: "Cancelled"
        case .untrustedCertificate: "This server's certificate isn't trusted"
        }
    }

    /// The message plus what the system reported, for places like Test Connection where the cause matters.
    public var detailedMessage: String {
        switch self {
        case let .unreachable(detail) where !detail.isEmpty: "\(userMessage): \(detail)"
        case .timedOut: "\(userMessage) (URL error \(URLError.Code.timedOut.rawValue))"
        default: userMessage
        }
    }
}
