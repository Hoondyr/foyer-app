import Core
import Foundation
import LibraryManagerCore

extension SonarrClient {
    /// One page of monitored episodes without a file, newest air date first, with their series.
    public func missing(page: Int, pageSize: Int) async throws(APIError) -> PagedRecords<Episode> {
        try await http.send(.json(.get, "api/v3/wanted/missing", query: [
            URLQueryItem(name: "page", value: "\(page)"), URLQueryItem(name: "pageSize", value: "\(pageSize)"),
            URLQueryItem(name: "sortKey", value: "episodes.airDateUtc"), URLQueryItem(name: "sortDirection", value: "descending"),
            URLQueryItem(name: "includeSeries", value: "true"), URLQueryItem(name: "monitored", value: "true"),
        ]), on: connection)
    }

    /// Starts MissingEpisodeSearch for every monitored episode without a file.
    @discardableResult
    public func searchAllMissing() async throws(APIError) -> Int? {
        try await ManagerAPI.commandID(from: http.send(ManagerAPI.command(.object([
            "name": .string("MissingEpisodeSearch"), "monitored": .bool(true),
        ])), on: connection))
    }
}

extension Episode {
    /// Missing's own order, for merging several servers: newest air date first, no date last.
    public static func missingOrder(_ lhs: Episode, _ rhs: Episode) -> Bool {
        switch (lhs.airDateUtc, rhs.airDateUtc) {
        case let (left?, right?): left > right
        case (.some, nil): true
        default: false
        }
    }
}
