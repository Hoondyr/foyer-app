import Core
import Foundation
import LibraryManagerCore

/// Interactive search for one album.
public struct AlbumReleaseSearch: ReleaseSearching {
    public let client: any LidarrServicing
    public let album: Album
    public let artistName: String?

    public init(client: any LidarrServicing, album: Album, artistName: String? = nil) {
        self.client = client
        self.album = album
        self.artistName = artistName ?? album.artist?.artistName
    }

    public var title: String { artistName.map { "\($0) – \(album.title)" } ?? album.title }
    /// The album's length, so the list can estimate each release's bitrate (Lidarr sends none).
    public var runtimeMinutes: Int? {
        guard let ms = album.duration, ms > 0 else { return nil }
        return max(1, Int((Double(ms) / 60_000).rounded()))
    }
    public var showsLanguages: Bool { false }
    public var bitrateInKbps: Bool { true }
    public func search() async throws(APIError) -> [Release] { try await client.releases(albumID: album.id) }
    public func grab(_ release: Release) async throws(APIError) { try await client.grab(release) }
}
