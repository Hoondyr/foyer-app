import Foundation
import LibraryManagerCore

public enum SeriesFilterOption: String, CaseIterable, Sendable {
    case all, monitored, unmonitored, continuing, ended, missingEpisodes

    public var title: String {
        switch self {
        case .all: "All"
        case .monitored: "Monitored"
        case .unmonitored: "Unmonitored"
        case .continuing: "Continuing"
        case .ended: "Ended"
        case .missingEpisodes: "Missing Episodes"
        }
    }
}

public enum SeriesSortOption: String, CaseIterable, Sendable {
    case title, dateAdded, nextAiring, sizeOnDisk

    public var title: String {
        switch self {
        case .title: "Title"
        case .dateAdded: "Date Added"
        case .nextAiring: "Next Airing"
        case .sizeOnDisk: "Size on Disk"
        }
    }
}

public enum SeriesFilter {
    public static func apply(_ series: [Series], query: String, filter: SeriesFilterOption, sort: SeriesSortOption) -> [Series] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching = series.filter { item in
            guard matches(item, filter) else { return false }
            guard !needle.isEmpty else { return true }
            return item.title.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
        return matching.sorted { before($0, $1, sort: sort) }
    }

    /// The same for rows from several servers. The same show on two servers sorts by server name next.
    public static func apply(_ series: [Served<Series>], query: String, filter: SeriesFilterOption, sort: SeriesSortOption) -> [Served<Series>] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching = series.filter { row in
            guard matches(row.item, filter) else { return false }
            guard !needle.isEmpty else { return true }
            return row.item.title.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
        return matching.sorted { lhs, rhs in
            if before(lhs.item, rhs.item, sort: sort) { return true }
            if before(rhs.item, lhs.item, sort: sort) { return false }
            return lhs.server.name.localizedStandardCompare(rhs.server.name) == .orderedAscending
        }
    }

    static func before(_ lhs: Series, _ rhs: Series, sort: SeriesSortOption) -> Bool {
        switch sort {
        case .title:
            byTitle(lhs, rhs)
        case .dateAdded:
            ordered(lhs.added, rhs.added, ascending: false) ?? byTitle(lhs, rhs)
        case .nextAiring:
            ordered(lhs.nextAiring, rhs.nextAiring, ascending: true) ?? byTitle(lhs, rhs)
        case .sizeOnDisk:
            ordered(lhs.statistics?.sizeOnDisk, rhs.statistics?.sizeOnDisk, ascending: false) ?? byTitle(lhs, rhs)
        }
    }

    static func matches(_ series: Series, _ filter: SeriesFilterOption) -> Bool {
        switch filter {
        case .all: true
        case .monitored: series.monitored
        case .unmonitored: !series.monitored
        case .continuing: series.status == .continuing || series.status == .upcoming
        case .ended: series.status == .ended
        case .missingEpisodes: series.statistics.map { $0.episodeFileCount < $0.episodeCount } ?? false
        }
    }

    static func byTitle(_ lhs: Series, _ rhs: Series) -> Bool {
        (lhs.sortTitle ?? lhs.title).localizedStandardCompare(rhs.sortTitle ?? rhs.title) == .orderedAscending
    }

    /// Orders two optional values with `nil` always last; returns nil on a tie.
    static func ordered<T: Comparable>(_ lhs: T?, _ rhs: T?, ascending: Bool) -> Bool? {
        switch (lhs, rhs) {
        case let (l?, r?) where l != r: ascending ? l < r : l > r
        case (.some, nil): true
        case (nil, .some): false
        default: nil
        }
    }
}
