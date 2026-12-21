import Core
import Foundation
import Observation

/// One file the server would rename: Sonarr sends `episodeFileId`, Radarr `movieFileId`, Lidarr `trackFileId`.
public struct RenamePreview: Decodable, Identifiable, Hashable, Sendable {
    public let id: Int
    public let existingPath: String
    public let newPath: String

    public init(id: Int, existingPath: String, newPath: String) {
        self.id = id
        self.existingPath = existingPath
        self.newPath = newPath
    }

    /// What the sheet shows: the file names, or the whole paths when only the folder changes.
    public var displayNames: (existing: String, new: String) {
        let existingName = existingPath.split(separator: "/").last.map(String.init) ?? existingPath
        let newName = newPath.split(separator: "/").last.map(String.init) ?? newPath
        return existingName == newName ? (existingPath, newPath) : (existingName, newName)
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let id = try c.decodeIfPresent(Int.self, forKey: .episodeFileId) ?? c.decodeIfPresent(Int.self, forKey: .movieFileId)
            ?? c.decodeIfPresent(Int.self, forKey: .trackFileId) else {
            throw DecodingError.keyNotFound(CodingKeys.episodeFileId, .init(codingPath: c.codingPath, debugDescription: "Rename preview without a file id"))
        }
        self.id = id
        existingPath = try c.decode(String.self, forKey: .existingPath)
        newPath = try c.decode(String.self, forKey: .newPath)
    }

    private enum CodingKeys: String, CodingKey { case episodeFileId, movieFileId, trackFileId, existingPath, newPath }
}

/// The rename sheet: the server's preview, every file checked to start with.
@MainActor @Observable
public final class RenameModel {
    public private(set) var previews: Loadable<[RenamePreview]> = .idle
    public var selected: Set<Int> = []
    private let loadPreviews: @Sendable () async throws(APIError) -> [RenamePreview]

    public init(load: @escaping @Sendable () async throws(APIError) -> [RenamePreview]) {
        loadPreviews = load
    }

    public func load() async {
        previews = .loading(previous: previews.value)
        do throws(APIError) {
            let loaded = try await loadPreviews()
            previews = .loaded(loaded)
            selected = Set(loaded.map(\.id))
        } catch {
            previews = .failed(error, previous: previews.value)
        }
    }

    public func toggle(_ id: Int) {
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
    }

    public var selectedIDs: [Int] { selected.sorted() }

    public var buttonTitle: String { selected.count == 1 ? "Rename 1 File" : "Rename \(selected.count) Files" }
}
