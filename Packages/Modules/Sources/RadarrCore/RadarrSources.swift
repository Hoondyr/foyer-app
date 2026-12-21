import Core
import Foundation
import LibraryManagerCore

public struct RadarrCalendarSource: CalendarSource {
    public let instance: ServiceInstance
    private let http: HTTPClient
    private let connections: any ConnectionProvider
    private let calendar: Calendar

    public init(instance: ServiceInstance, http: HTTPClient, connections: any ConnectionProvider, calendar: Calendar = .current) {
        self.instance = instance
        self.http = http
        self.connections = connections
        self.calendar = calendar
    }

    /// Radarr sends release days as UTC midnight. Keep the day, place it at local midnight.
    private func localDay(_ date: Date) -> Date {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let parts = utc.dateComponents([.year, .month, .day], from: date)
        return calendar.date(from: DateComponents(year: parts.year, month: parts.month, day: parts.day)) ?? date
    }

    /// One event per release type (cinema, digital, physical) that falls inside the range.
    public func events(in range: DateInterval) async throws(APIError) -> [CalendarEvent] {
        let connection = try await connections.connection(for: instance)
        let movies = try await RadarrClient(http: http, connection: connection).calendar(start: range.start, end: range.end)
        return movies.flatMap { movie -> [CalendarEvent] in
            let releases: [(key: String, label: String, date: Date?)] = [
                ("cinema", "In Cinemas", movie.inCinemas),
                ("digital", "Digital Release", movie.digitalRelease),
                ("physical", "Physical Release", movie.physicalRelease),
            ]
            return releases.compactMap { release in
                guard let date = release.date.map(localDay), range.contains(date) else { return nil }
                return CalendarEvent(
                    id: "radarr-\(instance.id.uuidString.lowercased())-movie-\(movie.id)-\(release.key)",
                    date: date,
                    title: movie.title,
                    subtitle: release.label,
                    detail: movie.studio,
                    poster: CoverImages.smallPoster(movie.images, connection: connection),
                    hasFile: movie.hasFile,
                    instanceID: instance.id,
                    kindID: instance.kindID,
                    isAllDay: true,
                    mediaID: movie.id
                )
            }
        }
    }
}

public struct RadarrActivitySource: ActivitySource {
    public let instance: ServiceInstance
    private let http: HTTPClient
    private let connections: any ConnectionProvider

    public init(instance: ServiceInstance, http: HTTPClient, connections: any ConnectionProvider) {
        self.instance = instance
        self.http = http
        self.connections = connections
    }

    private var prefix: String { "radarr-\(instance.id.uuidString.lowercased())-q-" }

    public func items() async throws(APIError) -> [ActivityItem] {
        let connection = try await connections.connection(for: instance)
        return try await RadarrClient(http: http, connection: connection).queue().map { record in
            ActivityItem(
                id: prefix + "\(record.id)",
                title: record.movie?.title ?? record.title ?? "Unknown",
                subtitle: record.movie?.year.map(String.init),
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
        let client = RadarrClient(http: http, connection: connection)
        await refreshDownloadClients(
            start: { () async throws(APIError) -> Int? in try await client.refreshMonitoredDownloads() },
            status: { id async throws(APIError) in try await client.commandStatus(id: id) }
        )
    }

    public func remove(itemID: String, blocklist: Bool) async throws(APIError) {
        guard itemID.hasPrefix(prefix), let id = Int(itemID.dropFirst(prefix.count)) else { throw .notFound }
        let connection = try await connections.connection(for: instance)
        try await RadarrClient(http: http, connection: connection).removeQueueItem(id: id, blocklist: blocklist)
    }
}
