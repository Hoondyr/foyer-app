import Core
import Foundation
import LibraryManagerCore

/// One Radarr history record.
public struct RadarrHistoryRecord: Decodable, Sendable {
    public var fields: HistoryFields
    public var movieID: Int?
    public var movieTitle: String?
    public var year: Int?
    public var movieImages: [MediaImage]

    private struct MovieTitle: Decodable { var title: String?; var year: Int?; var images: [MediaImage]? }

    public init(from decoder: any Decoder) throws {
        fields = try HistoryFields(from: decoder)
        let container = try decoder.container(keyedBy: CodingKeys.self)
        movieID = try container.decodeIfPresent(Int.self, forKey: .movieId)
        let movie = try? container.decodeIfPresent(MovieTitle.self, forKey: .movie)
        movieTitle = movie?.title
        year = movie?.year
        movieImages = movie?.images ?? []
    }

    private enum CodingKeys: String, CodingKey { case movieId, movie }
}

public enum RadarrHistory {
    /// The `eventType` numbers behind each filter, as in Radarr's own filter menu.
    public static func eventTypes(_ filter: HistoryFilter) -> [Int] {
        switch filter {
        case .all: []
        case .grabbed: [1]
        case .imported: [3]
        case .failed: [4]
        case .deleted: [6]
        case .renamed: [8]
        case .ignored: [9]
        }
    }

    /// With a connection, each item carries the movie poster (Home's Recently Added).
    public static func items(_ records: [RadarrHistoryRecord], instance: ServiceInstance, connection: Connection? = nil) -> [HistoryItem] {
        records.map { record in
            historyItem(record.fields, instance: instance, mediaTitle: title(record), episode: nil, mediaID: record.movieID,
                        poster: connection.flatMap { CoverImages.smallPoster(record.movieImages, connection: $0) })
        }
    }

    /// "Dune (2021)", the title alone without a year, or "Unknown Movie".
    static func title(_ record: RadarrHistoryRecord) -> String {
        guard let title = record.movieTitle, !title.isEmpty else { return "Unknown Movie" }
        guard let year = record.year, year > 0 else { return title }
        return "\(title) (\(year))"
    }
}

extension RadarrClient {
    public func history(page: Int, pageSize: Int, eventTypes: [Int]) async throws(APIError) -> PagedRecords<RadarrHistoryRecord> {
        let query = [
            URLQueryItem(name: "page", value: "\(page)"), URLQueryItem(name: "pageSize", value: "\(pageSize)"),
            URLQueryItem(name: "sortKey", value: "date"), URLQueryItem(name: "sortDirection", value: "descending"),
            URLQueryItem(name: "includeMovie", value: "true"),
        ] + eventTypes.map { URLQueryItem(name: "eventType", value: "\($0)") }
        return try await http.send(.json(.get, "api/v3/history", query: query), on: connection)
    }

    public func history(movieID: Int) async throws(APIError) -> [RadarrHistoryRecord] {
        try await http.send(.json(.get, "api/v3/history/movie", query: [
            URLQueryItem(name: "movieId", value: "\(movieID)"), URLQueryItem(name: "includeMovie", value: "true"),
        ]), on: connection)
    }

    public func markHistoryFailed(id: Int) async throws(APIError) {
        _ = try await http.send(ManagerAPI.markHistoryFailed(id: id), on: connection)
    }
}

/// Radarr's history for the Activity screen.
public struct RadarrHistorySource: HistorySource {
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
        let paged = try await RadarrClient(http: http, connection: connection)
            .history(page: page, pageSize: pageSize, eventTypes: RadarrHistory.eventTypes(filter))
        return HistoryPage(items: RadarrHistory.items(paged.records, instance: instance, connection: connection), totalRecords: paged.totalRecords)
    }

    public func markFailed(_ item: HistoryItem) async throws(APIError) {
        guard item.instanceID == instance.id, item.event.canMarkFailed else { throw .notFound }
        let connection = try await connections.connection(for: instance)
        try await RadarrClient(http: http, connection: connection).markHistoryFailed(id: item.serverID)
    }
}
