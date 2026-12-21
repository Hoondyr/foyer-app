import Foundation
import LibraryManagerCore

public enum MovieFilterOption: String, CaseIterable, Sendable {
    case all, monitored, unmonitored, downloaded, missing, unreleased

    public var title: String {
        switch self {
        case .all: "All"
        case .monitored: "Monitored"
        case .unmonitored: "Unmonitored"
        case .downloaded: "Downloaded"
        case .missing: "Missing"
        case .unreleased: "Unreleased"
        }
    }
}

public enum MovieSortOption: String, CaseIterable, Sendable {
    case title, dateAdded, releaseDate, sizeOnDisk

    public var title: String {
        switch self {
        case .title: "Title"
        case .dateAdded: "Date Added"
        case .releaseDate: "Release Date"
        case .sizeOnDisk: "Size on Disk"
        }
    }
}

extension Movie {
    /// The date people can usually watch it at home: digital, then physical, then cinemas.
    public var primaryReleaseDate: Date? { digitalRelease ?? physicalRelease ?? inCinemas }

    /// Whether no known release has happened yet (undated announced films count as unreleased).
    public func isUnreleased(now: Date) -> Bool {
        let dates = [inCinemas, digitalRelease, physicalRelease].compactMap { $0 }
        if dates.isEmpty { return status == .announced || status == .tba }
        return dates.allSatisfy { $0 > now }
    }
}

public enum MovieFilter {
    public static func apply(_ movies: [Movie], query: String, filter: MovieFilterOption, sort: MovieSortOption, now: Date = .now) -> [Movie] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return movies
            .filter { movie in
                guard matches(movie, filter, now: now) else { return false }
                guard !needle.isEmpty else { return true }
                return movie.title.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            }
            .sorted { before($0, $1, sort: sort) }
    }

    /// The same for rows from several servers. The same movie on two servers sorts by server name next.
    public static func apply(_ movies: [Served<Movie>], query: String, filter: MovieFilterOption, sort: MovieSortOption, now: Date = .now) -> [Served<Movie>] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return movies
            .filter { row in
                guard matches(row.item, filter, now: now) else { return false }
                guard !needle.isEmpty else { return true }
                return row.item.title.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            }
            .sorted { lhs, rhs in
                if before(lhs.item, rhs.item, sort: sort) { return true }
                if before(rhs.item, lhs.item, sort: sort) { return false }
                return lhs.server.name.localizedStandardCompare(rhs.server.name) == .orderedAscending
            }
    }

    static func before(_ lhs: Movie, _ rhs: Movie, sort: MovieSortOption) -> Bool {
        switch sort {
        case .title: byTitle(lhs, rhs)
        case .dateAdded: ordered(lhs.added, rhs.added) ?? byTitle(lhs, rhs)
        case .releaseDate: ordered(lhs.primaryReleaseDate, rhs.primaryReleaseDate) ?? byTitle(lhs, rhs)
        case .sizeOnDisk: ordered(lhs.sizeOnDisk, rhs.sizeOnDisk) ?? byTitle(lhs, rhs)
        }
    }

    static func matches(_ movie: Movie, _ filter: MovieFilterOption, now: Date) -> Bool {
        switch filter {
        case .all: true
        case .monitored: movie.monitored
        case .unmonitored: !movie.monitored
        case .downloaded: movie.hasFile
        case .missing: movie.monitored && !movie.hasFile && (movie.isAvailable ?? false)
        case .unreleased: movie.isUnreleased(now: now)
        }
    }

    static func byTitle(_ lhs: Movie, _ rhs: Movie) -> Bool {
        (lhs.sortTitle ?? lhs.title).localizedStandardCompare(rhs.sortTitle ?? rhs.title) == .orderedAscending
    }

    /// Descending, `nil` last; nil on a tie.
    static func ordered<T: Comparable>(_ lhs: T?, _ rhs: T?) -> Bool? {
        switch (lhs, rhs) {
        case let (l?, r?) where l != r: l > r
        case (.some, nil): true
        case (nil, .some): false
        default: nil
        }
    }
}
