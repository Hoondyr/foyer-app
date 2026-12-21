import Core
import Foundation
import LibraryManagerCore

public enum LidarrCovers {
    /// Lidarr keeps 500 and 250 pixel tall copies of posters and covers; its web UI uses them.
    static let smallHeight = 500

    /// The album's cover: Lidarr's copies, then Deezer, then the artist's poster chain.
    public static func albumCover(_ album: Album, artist: Artist? = nil, connection: Connection) -> ImageSource? {
        chain([
            CoverImages.source(album.images, type: .cover, connection: connection, version: .v1, resizedHeight: smallHeight),
            album.foreignAlbumId.flatMap { ExternalArt.source(.album($0)) },
            (artist ?? album.artist).flatMap { artistPoster($0, connection: connection) },
        ])
    }

    /// Lidarr's small copy, then the public copy, then Deezer, then the newest album's cover
    /// (each only reached when everything before it fails or is missing).
    public static func artistPoster(_ artist: Artist, connection: Connection) -> ImageSource? {
        chain([
            CoverImages.source(artist.images, type: .poster, connection: connection, version: .v1, resizedHeight: smallHeight),
            artist.foreignArtistId.flatMap { ExternalArt.source(.artist($0)) },
            newestCover(artist, connection: connection),
        ])
    }

    /// The cover of the artist's newest album: Lidarr's metadata copy, then Deezer's.
    static func newestCover(_ artist: Artist, connection: Connection) -> ImageSource? {
        guard let album = artist.lastAlbum else { return nil }
        return chain([
            CoverImages.source(album.images, type: .cover, connection: connection, version: .v1),
            album.foreignAlbumId.flatMap { ExternalArt.source(.album($0)) },
        ])
    }

    /// One source that tries each given source (and its own fallbacks) in order.
    static func chain(_ sources: [ImageSource?]) -> ImageSource? {
        var seen = Set<URL>()
        let flat = sources.compactMap { $0 }
            .flatMap { [ImageSource(url: $0.url, headers: $0.headers)] + $0.fallbacks }
            .filter { seen.insert($0.url).inserted }
        guard let first = flat.first else { return nil }
        return ImageSource(url: first.url, headers: first.headers, fallbacks: Array(flat.dropFirst()))
    }

    /// A search result's poster. The artist isn't added yet, so the server only offers a proxy
    /// that downloads the public image first; asking the public host directly is quicker.
    public static func lookupPoster(_ lookup: ArtistLookup, connection: Connection) -> ImageSource? {
        guard let source = CoverImages.source(lookup.images, type: .poster, connection: connection, version: .v1) else { return nil }
        guard let remote = source.fallbacks.first else { return source }
        return ImageSource(url: remote.url, headers: remote.headers, fallbacks: [ImageSource(url: source.url, headers: source.headers)])
    }

    public static func artistBackdrop(_ artist: Artist, connection: Connection) -> ImageSource? {
        CoverImages.source(artist.images, type: .fanart, connection: connection, version: .v1)
    }

    /// For an artist Lidarr has no background for, shown blurred: the Deezer picture, then the newest album's cover.
    public static func artistBackdropFallback(_ artist: Artist, connection: Connection) -> ImageSource? {
        chain([
            artist.foreignArtistId.flatMap { ExternalArt.source(.artist($0)) },
            newestCover(artist, connection: connection),
        ])
    }
}

public struct LidarrCalendarSource: CalendarSource {
    public let instance: ServiceInstance
    private let http: HTTPClient
    private let connections: any ConnectionProvider

    public init(instance: ServiceInstance, http: HTTPClient, connections: any ConnectionProvider) {
        self.instance = instance
        self.http = http
        self.connections = connections
    }

    public func events(in range: DateInterval) async throws(APIError) -> [CalendarEvent] {
        let connection = try await connections.connection(for: instance)
        let albums = try await LidarrClient(http: http, connection: connection).calendar(start: range.start, end: range.end)
        return LidarrCalendar.events(albums, instance: instance, connection: connection)
    }
}

public enum LidarrCalendar {
    public static func events(_ albums: [Album], instance: ServiceInstance, connection: Connection) -> [CalendarEvent] {
        albums.compactMap { album in
            guard let date = album.releaseDate else { return nil }
            return CalendarEvent(
                id: "lidarr-\(instance.id.uuidString.lowercased())-alb-\(album.id)",
                date: date,
                title: album.artist?.artistName ?? "Unknown Artist",
                subtitle: album.title,
                detail: album.albumType,
                poster: LidarrCovers.albumCover(album, connection: connection),
                hasFile: album.statistics?.isComplete ?? false,
                instanceID: instance.id,
                kindID: instance.kindID,
                mediaID: album.id
            )
        }
    }
}

public struct LidarrActivitySource: ActivitySource {
    public let instance: ServiceInstance
    private let http: HTTPClient
    private let connections: any ConnectionProvider

    public init(instance: ServiceInstance, http: HTTPClient, connections: any ConnectionProvider) {
        self.instance = instance
        self.http = http
        self.connections = connections
    }

    private var prefix: String { "lidarr-\(instance.id.uuidString.lowercased())-q-" }

    public func items() async throws(APIError) -> [ActivityItem] {
        let connection = try await connections.connection(for: instance)
        return try await LidarrClient(http: http, connection: connection).queue().map { record in
            ActivityItem(
                id: prefix + "\(record.id)",
                title: record.artist?.artistName ?? record.title ?? "Unknown",
                subtitle: record.album?.title,
                progress: downloadProgress(size: record.size, sizeLeft: record.sizeleft),
                status: activityStatus(status: record.status, trackedDownloadState: record.trackedDownloadState),
                timeLeft: TimeLeftParser.parse(record.timeleft),
                sizeBytes: Int64(record.size),
                message: queueMessage(errorMessage: record.errorMessage, statusMessages: record.statusMessages),
                instanceID: instance.id,
                kindID: instance.kindID,
                downloadID: record.downloadId,
                needsImportAction: needsImportAction(status: record.status, trackedDownloadState: record.trackedDownloadState)
            )
        }
    }

    public func refreshFromDownloadClients() async {
        guard let connection = try? await connections.connection(for: instance) else { return }
        let client = LidarrClient(http: http, connection: connection)
        await refreshDownloadClients(
            start: { () async throws(APIError) -> Int? in try await client.refreshMonitoredDownloads() },
            status: { id async throws(APIError) in try await client.commandStatus(id: id) }
        )
    }

    public func remove(itemID: String, blocklist: Bool) async throws(APIError) {
        guard itemID.hasPrefix(prefix), let id = Int(itemID.dropFirst(prefix.count)) else { throw .notFound }
        let connection = try await connections.connection(for: instance)
        try await LidarrClient(http: http, connection: connection).removeQueueItem(id: id, blocklist: blocklist)
    }
}

/// Queue records folded into one state per album.
func lidarrDownloads(_ records: [LidarrQueueRecord]) -> [Int: DownloadState] {
    DownloadState.byID(records, id: { $0.albumId ?? $0.album?.id }) {
        downloadState(status: $0.status, trackedDownloadState: $0.trackedDownloadState, size: $0.size, sizeleft: $0.sizeleft, timeleft: $0.timeleft)
    }
}
