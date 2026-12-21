import Foundation

/// An image URL plus any headers needed to fetch it (for example the API key), and other
/// copies of the same picture to try, in order, when this one can't be loaded.
public struct ImageSource: Hashable, Sendable {
    public let url: URL
    public let headers: [String: String]
    public let fallbacks: [ImageSource]

    public init(url: URL, headers: [String: String] = [:], fallbacks: [ImageSource] = []) {
        self.url = url
        self.headers = headers
        self.fallbacks = fallbacks
    }
}
