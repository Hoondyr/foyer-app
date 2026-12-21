import Core
import Foundation
import LibraryManagerCore
import Observation

/// One artist with its albums grouped by type. Searches run from the screen through the client,
/// so the banner can follow them.
@MainActor
@Observable
public final class ArtistDetailModel {
    public private(set) var artist: Loadable<Artist> = .idle
    public private(set) var albums: [Album] = []
    /// Queue state by album id, kept fresh by `refreshDownloads()` while the screen is open.
    public private(set) var downloads: [Int: DownloadState] = [:]
    public var lastActionError: APIError?

    @ObservationIgnored public let artistID: Int
    @ObservationIgnored public let client: any LidarrServicing
    @ObservationIgnored private let writes = SerialQueue()

    public init(artistID: Int, client: any LidarrServicing) {
        self.artistID = artistID
        self.client = client
    }

    /// Albums of one group: newest release first, undated last, then by title.
    public var albumsByGroup: [AlbumGroup: [Album]] {
        Dictionary(grouping: albums, by: \.group).mapValues { $0.sorted(by: Self.newestFirst) }
    }

    /// The groups that have albums, in Lidarr's order.
    public var groups: [AlbumGroup] {
        let present = Set(albums.map(\.group))
        return AlbumGroup.allCases.filter { present.contains($0) }
    }

    static func newestFirst(_ lhs: Album, _ rhs: Album) -> Bool {
        switch (lhs.releaseDate, rhs.releaseDate) {
        case let (l?, r?) where l != r: return l > r
        case (.some, nil): return true
        case (nil, .some): return false
        default:
            let order = lhs.title.localizedStandardCompare(rhs.title)
            return order == .orderedSame ? lhs.id < rhs.id : order == .orderedAscending
        }
    }

    public func canToggleAlbum(_ id: Int) -> Bool {
        guard let artist = artist.value, let album = albums.first(where: { $0.id == id }) else { return false }
        return LidarrMonitorRules.canToggle(monitored: album.monitored, artistMonitored: artist.monitored)
    }

    /// False when the album or its artist is unmonitored; the screen greys these out.
    public func isEffectivelyMonitored(_ album: Album) -> Bool {
        LidarrMonitorRules.isEffectivelyMonitored(artist: artist.value?.monitored ?? true, album: album.monitored)
    }

    public func load() async {
        let previous = artist.value
        artist = .loading(previous: previous)
        do {
            async let artistTask = client.artist(id: artistID)
            async let albumsTask = client.albums(artistID: artistID)
            let (loaded, loadedAlbums) = try await (artistTask, albumsTask)
            albums = loadedAlbums
            artist = .loaded(loaded)
        } catch let error as APIError {
            artist = error == .cancelled || Task.isCancelled ? .restoring(previous) : .failed(error, previous: previous)
        } catch {
            artist = Task.isCancelled || error is CancellationError
                ? .restoring(previous) : .failed(.unreachable(error.localizedDescription), previous: previous)
        }
    }

    /// Pull to refresh: has the server check its download clients now (the web UI's Queue refresh),
    /// then reads this screen's queue, so the status is current rather than up to a minute old.
    public func refreshFromDownloadClient() async {
        let client = client
        await refreshDownloadClients(
            start: { () async throws(APIError) -> Int? in try await client.refreshMonitoredDownloads() },
            status: { id async throws(APIError) in try await client.commandStatus(id: id) }
        )
        await refreshDownloads()
    }

    /// Asks the server what of this artist is downloading. A failed ask keeps what was known, quietly.
    /// When an album leaves the queue, the artist reloads once to show its new track count.
    public func refreshDownloads() async {
        let records: [LidarrQueueRecord]
        do { records = try await client.queueDetails(artistID: artistID) } catch { return }
        let next = lidarrDownloads(records)
        let left = !Set(downloads.keys).subtracting(next.keys).isEmpty
        // Keep the old state until the reload lands, so a cut-short or failed reload is tried again next poll.
        if left {
            await load()
            if Task.isCancelled { return }
            if case .failed = artist { return }
        }
        downloads = next
    }

    public func toggleArtistMonitored() async {
        await writes.run { await self.performToggleArtistMonitored() }
    }

    private func performToggleArtistMonitored() async {
        guard var current = artist.value else { return }
        let original = current
        current.monitored.toggle()
        artist = .loaded(current)
        do {
            try await client.setArtistMonitored(id: artistID, current.monitored)
        } catch {
            artist = .loaded(original)
            lastActionError = error
        }
    }

    public func toggleAlbumMonitored(_ id: Int) async {
        await writes.run { await self.performToggleAlbum(id) }
    }

    private func performToggleAlbum(_ id: Int) async {
        guard canToggleAlbum(id), let index = albums.firstIndex(where: { $0.id == id }) else { return }
        let original = albums[index].monitored
        albums[index].monitored = !original
        do {
            try await client.setAlbumsMonitored(ids: [id], !original)
        } catch {
            if let index = albums.firstIndex(where: { $0.id == id }) { albums[index].monitored = original }
            lastActionError = error
        }
    }

    public func delete(deleteFiles: Bool, addImportListExclusion: Bool) async -> Bool {
        do {
            try await client.deleteArtist(id: artistID, deleteFiles: deleteFiles, addImportListExclusion: addImportListExclusion)
            return true
        } catch {
            lastActionError = error
            return false
        }
    }

    /// Saves the Edit Artist form. An unchanged draft sends nothing.
    public func save(_ draft: ArtistEditDraft, moveFiles: Bool) async -> Bool {
        guard !draft.isEmpty else { return true }
        do {
            try await client.updateArtist(id: artistID, draft, moveFiles: moveFiles)
        } catch {
            lastActionError = error
            return false
        }
        await load()
        return true
    }

    /// Takes an album changed on the album screen, so the list shows it without a reload.
    public func replace(_ album: Album) {
        guard let index = albums.firstIndex(where: { $0.id == album.id }) else { return }
        albums[index] = album
    }
}
