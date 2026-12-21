import Core
import Foundation
import LibraryManagerCore
import Observation

/// One album with its tracks, grouped by disc.
@MainActor
@Observable
public final class AlbumDetailModel {
    public private(set) var album: Loadable<Album> = .idle
    public private(set) var artist: Artist?
    public private(set) var tracks: [Track] = []
    /// The album's track files (14b), newest track order.
    public private(set) var files: [MediaFile] = []
    /// The album's place in the queue, kept fresh by `refreshDownloads()` while the screen is open.
    public private(set) var download: DownloadState?
    public var fileSelection = FileSelection()
    public var lastActionError: APIError?

    @ObservationIgnored public let albumID: Int
    @ObservationIgnored public let client: any LidarrServicing
    @ObservationIgnored private let writes = SerialQueue()

    public init(albumID: Int, client: any LidarrServicing, artist: Artist? = nil) {
        self.albumID = albumID
        self.client = client
        self.artist = artist
    }

    /// Track lists per disc, in track order.
    public var tracksByMedium: [Int: [Track]] {
        Dictionary(grouping: tracks, by: \.mediumNumber).mapValues { $0.sorted(by: Self.trackOrder) }
    }

    public var media: [Int] { Set(tracks.map(\.mediumNumber)).sorted() }

    static func trackOrder(_ lhs: Track, _ rhs: Track) -> Bool {
        switch (lhs.absoluteTrackNumber, rhs.absoluteTrackNumber) {
        case let (l?, r?) where l != r: l < r
        case (.some, nil): true
        case (nil, .some): false
        default: lhs.id < rhs.id
        }
    }

    public var canToggleMonitored: Bool {
        guard let album = album.value else { return false }
        return LidarrMonitorRules.canToggle(monitored: album.monitored, artistMonitored: artist?.monitored ?? true)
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

    /// Asks the server whether this album is downloading, through its artist's queue. Waits for the
    /// album to load (it names the artist). A failed ask keeps what was known, quietly.
    /// When the download leaves the queue, the album reloads once to show its tracks.
    public func refreshDownloads() async {
        guard let artistID = album.value?.artistId ?? artist?.id else { return }
        let records: [LidarrQueueRecord]
        do { records = try await client.queueDetails(artistID: artistID) } catch { return }
        let next = lidarrDownloads(records)[albumID]
        let left = download != nil && next == nil
        // Keep the old state until the reload lands, so a cut-short or failed reload is tried again next poll.
        if left {
            await load()
            if Task.isCancelled { return }
            if case .failed = album { return }
        }
        download = next
    }

    public func load() async {
        let previous = album.value
        album = .loading(previous: previous)
        do {
            async let albumTask = client.album(id: albumID)
            async let tracksTask = client.tracks(albumID: albumID)
            let (loaded, loadedTracks) = try await (albumTask, tracksTask)
            tracks = loadedTracks
            album = .loaded(loaded)
            await loadFiles()
            // The album's own copy of its artist may be missing; the artist call has its monitored state.
            if let fetched = try? await client.artist(id: loaded.artistId) { artist = fetched }
        } catch let error as APIError {
            album = error == .cancelled || Task.isCancelled ? .restoring(previous) : .failed(error, previous: previous)
        } catch {
            album = Task.isCancelled || error is CancellationError
                ? .restoring(previous) : .failed(.unreachable(error.localizedDescription), previous: previous)
        }
    }

    public func toggleMonitored() async {
        await writes.run { await self.performToggle() }
    }

    private func performToggle() async {
        guard canToggleMonitored, var current = album.value else { return }
        let original = current
        current.monitored.toggle()
        album = .loaded(current)
        do {
            try await client.setAlbumsMonitored(ids: [albumID], current.monitored)
        } catch {
            album = .loaded(original)
            lastActionError = error
        }
    }

    // MARK: Files

    /// Files in track order. A failure keeps the files shown before; the album still loads.
    public func loadFiles() async {
        guard let loaded = try? await client.trackFiles(albumID: albumID) else { return }
        let position = Dictionary(tracks.compactMap { track in track.trackFileId.map { ($0, track.absoluteTrackNumber ?? Int.max) } },
                                  uniquingKeysWith: min)
        files = loaded.sorted { (position[$0.id] ?? Int.max, $0.id) < (position[$1.id] ?? Int.max, $1.id) }
        fileSelection.prune(to: Set(files.map(\.id)))
    }

    /// "Track 3 · Title" for a file card.
    public func fileLabel(_ file: MediaFile) -> String? {
        TrackFileText.label(fileID: file.id, tracks: tracks)
    }

    /// Deletes files from disk, then reloads the album so its tracks lose their marks.
    public func deleteFiles(ids: [Int]) async -> Bool {
        do {
            try await client.deleteTrackFiles(ids: ids)
            fileSelection.end()
            await load()
            return true
        } catch {
            lastActionError = error
            return false
        }
    }

    public func updateFiles(ids: [Int], _ edit: FileEdit) async -> Bool {
        do {
            try await client.updateTrackFiles(files.filter { ids.contains($0.id) }, edit)
            fileSelection.end()
            await loadFiles()
            return true
        } catch {
            lastActionError = error
            return false
        }
    }
}
