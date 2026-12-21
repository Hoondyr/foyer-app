import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Sends endpoints to a service instance and maps every failure to `APIError`.
public struct HTTPClient: Sendable {
    private let session: URLSession
    private let timeout: TimeInterval

    public init(session: URLSession = .foyer, timeout: TimeInterval = 15) {
        self.session = session
        self.timeout = timeout
    }

    public func send<R>(_ endpoint: Endpoint<R>, on connection: Connection) async throws(APIError) -> R {
        let request = try makeRequest(endpoint, on: connection)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            throw Self.map(error)
        } catch is CancellationError {
            throw .cancelled
        } catch {
            throw .unreachable(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw .unreachable("Not an HTTP response")
        }
        switch http.statusCode {
        case 200..<300:
            break
        case let status where endpoint.acceptedStatuses.contains(status):
            break
        case 401, 403:
            throw .unauthorized
        case 404:
            throw .notFound
        default:
            throw .server(status: http.statusCode, message: Self.errorMessage(in: data))
        }

        do {
            return try endpoint.decode(data)
        } catch {
            throw .decoding(String(describing: error))
        }
    }

    func makeRequest<R>(_ endpoint: Endpoint<R>, on connection: Connection) throws(APIError) -> URLRequest {
        let url = connection.baseURL.appending(path: endpoint.path)
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw .invalidURL(url.absoluteString)
        }
        if !endpoint.query.isEmpty {
            components.queryItems = endpoint.query
            // URLComponents leaves "+" alone, which servers read as a space.
            components.percentEncodedQuery = components.percentEncodedQuery?
                .replacingOccurrences(of: "+", with: "%2B")
        }
        guard let finalURL = components.url else { throw .invalidURL(url.absoluteString) }

        var request = URLRequest(url: finalURL, timeoutInterval: endpoint.timeout ?? timeout)
        // Library data changes on the server; a saved copy would show stale or unreachable servers as fine.
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.httpMethod = endpoint.method.rawValue
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        // A service that signs in another way (Beszel) sends an empty key and its own header.
        if !connection.apiKey.isEmpty {
            request.setValue(connection.apiKey, forHTTPHeaderField: "X-Api-Key")
        }
        for (name, value) in endpoint.headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        if let form = endpoint.form {
            var encoder = URLComponents()
            encoder.queryItems = form
            let encoded = (encoder.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B")
            request.httpBody = Data(encoded.utf8)
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        } else if let body = endpoint.body {
            do {
                request.httpBody = try JSONEncoder.server.encode(body)
            } catch {
                throw .encoding(String(describing: error))
            }
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    static func map(_ error: URLError) -> APIError {
        switch error.code {
        case .timedOut: .timedOut
        case .cancelled: .cancelled
        case .serverCertificateUntrusted, .serverCertificateHasUnknownRoot, .serverCertificateHasBadDate, .serverCertificateNotYetValid:
            .untrustedCertificate(host: error.failingURL.flatMap(CertificatePins.hostKey(for:)) ?? "")
        default: .unreachable("\(error.localizedDescription) (URL error \(error.code.rawValue))")
        }
    }

    /// Sonarr/Radarr send `[{"errorMessage": …}]` for validation errors and `{"message": …}`
    /// otherwise; Bazarr sends a bare JSON string.
    static func errorMessage(in data: Data) -> String? {
        guard let json = try? JSONDecoder().decode(JSONValue.self, from: data) else { return nil }
        let candidates: [JSONValue?] = [
            json[0]?["errorMessage"], json["message"], json["errorMessage"], json,
        ]
        for case let .string(message)? in candidates where !message.isEmpty {
            return message
        }
        return nil
    }
}
