import Core
import Foundation

/// A server tag, as `api/v3/tag` lists it.
public struct MediaTag: Codable, Identifiable, Hashable, Sendable {
    public let id: Int
    public let label: String

    public init(id: Int, label: String) {
        self.id = id
        self.label = label
    }
}

/// Where the tag picker gets and creates tags.
public protocol TagSource: Sendable {
    func tags() async throws(APIError) -> [MediaTag]
    func createTag(label: String) async throws(APIError) -> MediaTag
}

/// Tag names as the servers accept them: lowercase, with dashes for spaces.
public enum TagLabel {
    public static func normalized(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: "-")
    }

    /// The existing tag a typed name means, if any.
    public static func match(_ text: String, in tags: [MediaTag]) -> MediaTag? {
        let wanted = normalized(text)
        return tags.first { normalized($0.label) == wanted }
    }
}
