import Core
import Foundation
import LibraryManagerCore
import Observation

/// Every track file of one artist, grouped by album (newest release first), with Select mode.
@MainActor
@Observable
public final class ArtistFilesModel {
    public struct AlbumFiles: Identifiable, Sendable {
        public let album: Album?
        public let files: [MediaFile]
        public var id: Int { album?.id ?? 0 }
        public var title: String { album?.title ?? "Other Files" }
    }

    public private(set) var state: Loadable<[AlbumFiles]> = .idle
    public var selection = FileSelection()
    public var lastActionError: APIError?

    @ObservationIgnored public let artistID: Int
    @ObservationIgnored public let client: any LidarrServicing

    public init(artistID: Int, client: any LidarrServicing) {
        self.artistID = artistID
        self.client = client
    }

    public var allFiles: [MediaFile] { (state.value ?? []).flatMap(\.files) }

    public func load() async {
        let previous = state.value
        state = .loading(previous: previous)
        do {
            async let filesTask = client.trackFiles(artistID: artistID)
            async let albumsTask = client.albums(artistID: artistID)
            let (files, albums) = try await (filesTask, albumsTask)
            state = .loaded(Self.group(files: files, albums: albums))
            selection.prune(to: Set(files.map(\.id)))
        } catch let error as APIError {
            state = error == .cancelled || Task.isCancelled ? .restoring(previous) : .failed(error, previous: previous)
        } catch {
            state = Task.isCancelled || error is CancellationError
                ? .restoring(previous) : .failed(.unreachable(error.localizedDescription), previous: previous)
        }
    }

    /// Albums newest first (as Missing orders them); files in path order inside an album.
    static func group(files: [MediaFile], albums: [Album]) -> [AlbumFiles] {
        let byAlbum = Dictionary(grouping: files) { $0.albumID ?? 0 }
        let known = albums.sorted(by: Album.missingOrder).compactMap { album -> AlbumFiles? in
            guard let files = byAlbum[album.id], !files.isEmpty else { return nil }
            return AlbumFiles(album: album, files: files.sorted { ($0.path ?? "") < ($1.path ?? "") })
        }
        let knownIDs = Set(albums.map(\.id))
        let other = files.filter { !knownIDs.contains($0.albumID ?? 0) }
        return other.isEmpty ? known : known + [AlbumFiles(album: nil, files: other)]
    }

    public func deleteFiles(ids: [Int]) async -> Bool {
        do throws(APIError) {
            try await client.deleteTrackFiles(ids: ids)
            selection.end()
            await load()
            return true
        } catch {
            lastActionError = error
            return false
        }
    }

    public func updateFiles(ids: [Int], _ edit: FileEdit) async -> Bool {
        do throws(APIError) {
            try await client.updateTrackFiles(allFiles.filter { ids.contains($0.id) }, edit)
            selection.end()
            await load()
            return true
        } catch {
            lastActionError = error
            return false
        }
    }
}
