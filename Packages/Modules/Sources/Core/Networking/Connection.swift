import Foundation

/// Where and how to reach one service instance right now.
public struct Connection: Sendable, Hashable {
    public let baseURL: URL
    public let apiKey: String

    public init(baseURL: URL, apiKey: String) {
        self.baseURL = baseURL
        self.apiKey = apiKey
    }
}
