import Core
import Foundation
import LibraryManagerCore

extension RadarrClient {
    /// One page of monitored movies without a file, A to Z as in the web UI.
    public func missing(page: Int, pageSize: Int) async throws(APIError) -> PagedRecords<Movie> {
        try await http.send(.json(.get, "api/v3/wanted/missing", query: [
            URLQueryItem(name: "page", value: "\(page)"), URLQueryItem(name: "pageSize", value: "\(pageSize)"),
            URLQueryItem(name: "sortKey", value: "movieMetadata.sortTitle"), URLQueryItem(name: "sortDirection", value: "ascending"),
            URLQueryItem(name: "monitored", value: "true"),
        ]), on: connection)
    }

    /// Starts MissingMoviesSearch, with the body the web UI sends.
    @discardableResult
    public func searchAllMissing() async throws(APIError) -> Int? {
        try await ManagerAPI.commandID(from: http.send(ManagerAPI.command(.object([
            "name": .string("MissingMoviesSearch"), "filterKey": .string("monitored"), "filterValue": .string("true"),
        ])), on: connection))
    }
}

/// Words for a row on the Missing screen.
public enum MissingText {
    /// "Dune (2021)", or the title alone when there's no year.
    public static func title(_ movie: Movie) -> String {
        guard let year = movie.year, year > 0 else { return movie.title }
        return "\(movie.title) (\(year))"
    }

    /// "In Cinemas 12 Mar 2026 · Digital 3 Apr 2026", only for the dates that are set.
    public static func releases(_ movie: Movie) -> String? {
        let dates: [(String, Date?)] = [("In Cinemas", movie.inCinemas), ("Digital", movie.digitalRelease), ("Physical", movie.physicalRelease)]
        let parts = dates.compactMap { label, date in date.map { "\(label) \($0.formatted(date: .abbreviated, time: .omitted))" } }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

extension Movie {
    /// Missing's own order, for merging several servers: sort title A to Z.
    public static func missingOrder(_ lhs: Movie, _ rhs: Movie) -> Bool {
        (lhs.sortTitle ?? lhs.title).localizedStandardCompare(rhs.sortTitle ?? rhs.title) == .orderedAscending
    }
}
