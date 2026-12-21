import Core
import Foundation
import LibraryManagerCore

/// The episode a history record is about, as far as the history list needs it.
public struct SonarrHistoryEpisode: Decodable, Sendable {
    public var seasonNumber: Int
    public var episodeNumber: Int
    public var title: String?
}

/// One Sonarr history record.
public struct SonarrHistoryRecord: Decodable, Sendable {
    public var fields: HistoryFields
    public var seriesID: Int?
    public var seriesTitle: String?
    public var episode: SonarrHistoryEpisode?
    public var seriesImages: [MediaImage]

    private struct SeriesTitle: Decodable { var title: String?; var images: [MediaImage]? }

    public init(from decoder: any Decoder) throws {
        fields = try HistoryFields(from: decoder)
        let container = try decoder.container(keyedBy: CodingKeys.self)
        seriesID = try container.decodeIfPresent(Int.self, forKey: .seriesId)
        let series = try? container.decodeIfPresent(SeriesTitle.self, forKey: .series)
        seriesTitle = series?.title
        seriesImages = series?.images ?? []
        episode = try? container.decodeIfPresent(SonarrHistoryEpisode.self, forKey: .episode)
    }

    private enum CodingKeys: String, CodingKey { case seriesId, series, episode }
}

public enum SonarrHistory {
    /// The `eventType` numbers behind each filter, as in Sonarr's own filter menu.
    public static func eventTypes(_ filter: HistoryFilter) -> [Int] {
        switch filter {
        case .all: []
        case .grabbed: [1]
        case .imported: [3]
        case .failed: [4]
        case .deleted: [5]
        case .renamed: [6]
        case .ignored: [7]
        }
    }

    /// With a connection, each item carries the series poster (Home's Recently Added).
    public static func items(_ records: [SonarrHistoryRecord], instance: ServiceInstance, connection: Connection? = nil) -> [HistoryItem] {
        records.map { record in
            historyItem(
                record.fields, instance: instance,
                mediaTitle: record.seriesTitle ?? "Unknown Series",
                episode: record.episode.map { episodeLabel(season: $0.seasonNumber, episode: $0.episodeNumber, title: $0.title) },
                mediaID: record.seriesID,
                poster: connection.flatMap { CoverImages.smallPoster(record.seriesImages, connection: $0) }
            )
        }
    }
}

extension SonarrClient {
    static let historyIncludes = [
        URLQueryItem(name: "includeSeries", value: "true"), URLQueryItem(name: "includeEpisode", value: "true"),
    ]

    static func pagedHistoryQuery(page: Int, pageSize: Int) -> [URLQueryItem] {
        [
            URLQueryItem(name: "page", value: "\(page)"), URLQueryItem(name: "pageSize", value: "\(pageSize)"),
            URLQueryItem(name: "sortKey", value: "date"), URLQueryItem(name: "sortDirection", value: "descending"),
        ] + historyIncludes
    }

    public func history(page: Int, pageSize: Int, eventTypes: [Int]) async throws(APIError) -> PagedRecords<SonarrHistoryRecord> {
        let query = Self.pagedHistoryQuery(page: page, pageSize: pageSize) + eventTypes.map { URLQueryItem(name: "eventType", value: "\($0)") }
        return try await http.send(.json(.get, "api/v3/history", query: query), on: connection)
    }

    public func history(seriesID: Int) async throws(APIError) -> [SonarrHistoryRecord] {
        try await http.send(.json(.get, "api/v3/history/series", query: [URLQueryItem(name: "seriesId", value: "\(seriesID)")] + Self.historyIncludes), on: connection)
    }

    /// The episode's latest 100 events, which is all of them in practice.
    public func history(episodeID: Int) async throws(APIError) -> [SonarrHistoryRecord] {
        let query = [URLQueryItem(name: "episodeId", value: "\(episodeID)")] + Self.pagedHistoryQuery(page: 1, pageSize: 100)
        let page: PagedRecords<SonarrHistoryRecord> = try await http.send(.json(.get, "api/v3/history", query: query), on: connection)
        return page.records
    }

    public func markHistoryFailed(id: Int) async throws(APIError) {
        _ = try await http.send(ManagerAPI.markHistoryFailed(id: id), on: connection)
    }
}

/// Sonarr's history for the Activity screen.
public struct SonarrHistorySource: HistorySource {
    public let instance: ServiceInstance
    private let http: HTTPClient
    private let connections: any ConnectionProvider

    public init(instance: ServiceInstance, http: HTTPClient, connections: any ConnectionProvider) {
        self.instance = instance
        self.http = http
        self.connections = connections
    }

    public func history(page: Int, pageSize: Int, filter: HistoryFilter) async throws(APIError) -> HistoryPage {
        let connection = try await connections.connection(for: instance)
        let paged = try await SonarrClient(http: http, connection: connection)
            .history(page: page, pageSize: pageSize, eventTypes: SonarrHistory.eventTypes(filter))
        return HistoryPage(items: SonarrHistory.items(paged.records, instance: instance, connection: connection), totalRecords: paged.totalRecords)
    }

    public func markFailed(_ item: HistoryItem) async throws(APIError) {
        guard item.instanceID == instance.id, item.event.canMarkFailed else { throw .notFound }
        let connection = try await connections.connection(for: instance)
        try await SonarrClient(http: http, connection: connection).markHistoryFailed(id: item.serverID)
    }
}
