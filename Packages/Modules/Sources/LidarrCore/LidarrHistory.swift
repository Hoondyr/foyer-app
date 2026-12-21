import Core
import Foundation
import LibraryManagerCore

/// One Lidarr history record.
public struct LidarrHistoryRecord: Decodable, Sendable {
    public var fields: HistoryFields
    public var artistTitle: String?
    public var albumID: Int?
    public var albumTitle: String?
    public var trackTitle: String?
    public var albumImages: [MediaImage]

    private struct Named: Decodable {
        var artistName: String?
        var title: String?
        var images: [MediaImage]?
    }

    public init(from decoder: any Decoder) throws {
        fields = try HistoryFields(from: decoder)
        let container = try decoder.container(keyedBy: CodingKeys.self)
        artistTitle = (try? container.decodeIfPresent(Named.self, forKey: .artist))?.artistName
        let albumID = try? container.decodeIfPresent(Int.self, forKey: .albumId)
        self.albumID = (albumID ?? 0) > 0 ? albumID : nil
        let album = try? container.decodeIfPresent(Named.self, forKey: .album)
        albumTitle = album?.title
        albumImages = album?.images ?? []
        trackTitle = (try? container.decodeIfPresent(Named.self, forKey: .track))?.title
    }

    private enum CodingKeys: String, CodingKey { case artist, albumId, album, track }
}

public enum LidarrHistory {
    /// The `eventType` numbers behind each filter, as in Lidarr's own filter menu.
    public static func eventTypes(_ filter: HistoryFilter) -> [Int] {
        switch filter {
        case .all: []
        case .grabbed: [1]
        case .imported: [3]
        case .failed: [4]
        case .deleted: [5]
        case .renamed: [6]
        case .ignored: [10]
        }
    }

    /// "Album · Track", or just one of them.
    public static func detailLine(album: String?, track: String?) -> String? {
        let parts = [album, track].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// With a connection, each item carries the album cover (Home's Recently Added).
    public static func items(_ records: [LidarrHistoryRecord], instance: ServiceInstance, connection: Connection? = nil) -> [HistoryItem] {
        records.map { record in
            historyItem(
                record.fields, instance: instance,
                mediaTitle: record.artistTitle ?? "Unknown Artist",
                episode: detailLine(album: record.albumTitle, track: record.trackTitle),
                mediaID: record.albumID,
                poster: connection.flatMap {
                    CoverImages.source(record.albumImages, type: .cover, connection: $0, version: .v1, resizedHeight: LidarrCovers.smallHeight)
                }
            )
        }
    }

    /// For an album screen: the track is enough, since the album is the screen.
    public static func albumItems(_ records: [LidarrHistoryRecord], instance: ServiceInstance) -> [HistoryItem] {
        records.map { record in
            historyItem(
                record.fields, instance: instance,
                mediaTitle: record.artistTitle ?? "Unknown Artist",
                episode: record.trackTitle,
                mediaID: record.albumID
            )
        }
    }
}

extension LidarrClient {
    static let historyIncludes = [
        URLQueryItem(name: "includeArtist", value: "true"),
        URLQueryItem(name: "includeAlbum", value: "true"),
        URLQueryItem(name: "includeTrack", value: "true"),
    ]

    public func history(page: Int, pageSize: Int, eventTypes: [Int]) async throws(APIError) -> PagedRecords<LidarrHistoryRecord> {
        let query = [
            URLQueryItem(name: "page", value: "\(page)"), URLQueryItem(name: "pageSize", value: "\(pageSize)"),
            URLQueryItem(name: "sortKey", value: "date"), URLQueryItem(name: "sortDirection", value: "descending"),
        ] + Self.historyIncludes + eventTypes.map { URLQueryItem(name: "eventType", value: "\($0)") }
        return try await http.send(.json(.get, "api/v1/history", query: query), on: connection)
    }

    public func history(artistID: Int, albumID: Int?) async throws(APIError) -> [LidarrHistoryRecord] {
        var query = [URLQueryItem(name: "artistId", value: "\(artistID)")]
        if let albumID { query.append(URLQueryItem(name: "albumId", value: "\(albumID)")) }
        return try await http.send(.json(.get, "api/v1/history/artist", query: query + Self.historyIncludes), on: connection)
    }

    public func markHistoryFailed(id: Int) async throws(APIError) {
        _ = try await http.send(ManagerAPI.markHistoryFailed(id: id, version: Self.version), on: connection)
    }
}

/// Lidarr's history for the Activity screen.
public struct LidarrHistorySource: HistorySource {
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
        let paged = try await LidarrClient(http: http, connection: connection)
            .history(page: page, pageSize: pageSize, eventTypes: LidarrHistory.eventTypes(filter))
        return HistoryPage(items: LidarrHistory.items(paged.records, instance: instance, connection: connection), totalRecords: paged.totalRecords)
    }

    public func markFailed(_ item: HistoryItem) async throws(APIError) {
        guard item.instanceID == instance.id, item.event.canMarkFailed else { throw .notFound }
        let connection = try await connections.connection(for: instance)
        try await LidarrClient(http: http, connection: connection).markHistoryFailed(id: item.serverID)
    }
}
