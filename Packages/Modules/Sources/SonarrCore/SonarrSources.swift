import Core
import Foundation
import LibraryManagerCore

public struct SonarrCalendarSource: CalendarSource {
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
        let episodes = try await SonarrClient(http: http, connection: connection).calendar(start: range.start, end: range.end)
        return episodes.compactMap { episode in
            guard let date = episode.airDateUtc else { return nil }
            return CalendarEvent(
                id: "sonarr-\(instance.id.uuidString.lowercased())-ep-\(episode.id)",
                date: date,
                title: episode.series?.title ?? "Unknown Series",
                subtitle: episodeLabel(season: episode.seasonNumber, episode: episode.episodeNumber, title: episode.title),
                detail: episode.series?.network,
                poster: episode.series.flatMap { CoverImages.smallPoster($0.images, connection: connection) },
                hasFile: episode.hasFile,
                instanceID: instance.id,
                kindID: instance.kindID,
                mediaID: episode.seriesId
            )
        }
    }
}

public struct SonarrActivitySource: ActivitySource {
    public let instance: ServiceInstance
    private let http: HTTPClient
    private let connections: any ConnectionProvider

    public init(instance: ServiceInstance, http: HTTPClient, connections: any ConnectionProvider) {
        self.instance = instance
        self.http = http
        self.connections = connections
    }

    private var prefix: String { "sonarr-\(instance.id.uuidString.lowercased())-q-" }

    public func items() async throws(APIError) -> [ActivityItem] {
        let connection = try await connections.connection(for: instance)
        return try await SonarrClient(http: http, connection: connection).queue().map { record in
            ActivityItem(
                id: prefix + "\(record.id)",
                title: record.series?.title ?? record.title ?? "Unknown",
                subtitle: record.episode.map { episodeLabel(season: $0.seasonNumber, episode: $0.episodeNumber, title: $0.title) },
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
        let client = SonarrClient(http: http, connection: connection)
        await refreshDownloadClients(
            start: { () async throws(APIError) -> Int? in try await client.refreshMonitoredDownloads() },
            status: { id async throws(APIError) in try await client.commandStatus(id: id) }
        )
    }

    public func remove(itemID: String, blocklist: Bool) async throws(APIError) {
        guard itemID.hasPrefix(prefix), let id = Int(itemID.dropFirst(prefix.count)) else { throw .notFound }
        let connection = try await connections.connection(for: instance)
        try await SonarrClient(http: http, connection: connection).removeQueueItem(id: id, blocklist: blocklist)
    }
}
