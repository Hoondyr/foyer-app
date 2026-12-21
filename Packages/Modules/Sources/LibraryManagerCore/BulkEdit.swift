import Core
import Foundation

/// How a bulk tag change combines with each item's existing tags.
public enum TagMode: String, CaseIterable, Sendable {
    case add, remove, replace

    public var title: String { rawValue.capitalized }
}

/// The wording of the delete sheet for series or movies: its title, and whether their files go too.
public struct MediaDeletePrompt: Hashable, Sendable {
    public let title: String
    public let filesNote: String

    public init?(titles: [String], nounPlural: String, deleteFiles: Bool) {
        guard let first = titles.first else { return nil }
        title = titles.count == 1 ? "Delete \(first)?" : "Delete \(titles.count) \(nounPlural)?"
        filesNote = deleteFiles
            ? (titles.count == 1 ? "Its files will be deleted from disk." : "Their files will be deleted from disk.")
            : "Files stay on disk."
    }
}

extension ManagerAPI {
    /// PUT api/v3/{series|movie}/editor: changes the same fields on many items at once.
    public static func editor(_ kind: String, _ body: JSONValue, version: APIVersion = .v3) -> Endpoint<JSONValue> {
        .raw(.put, "\(version.prefix)/\(kind)/editor", body: body)
    }

    /// DELETE api/v3/{series|movie}/editor: removes many items from the library at once.
    public static func deleteEditor(_ kind: String, _ body: JSONValue, version: APIVersion = .v3) -> Endpoint<EmptyResponse> {
        .empty(.delete, "\(version.prefix)/\(kind)/editor", body: body)
    }
}
