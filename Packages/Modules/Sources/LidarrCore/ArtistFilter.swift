import Foundation
import LibraryManagerCore

public enum ArtistFilterOption: String, CaseIterable, Sendable {
    case all, monitored, unmonitored, continuing, ended, missingTracks

    public var title: String {
        switch self {
        case .all: "All"
        case .monitored: "Monitored"
        case .unmonitored: "Unmonitored"
        case .continuing: "Continuing"
        case .ended: "Ended"
        case .missingTracks: "Missing Tracks"
        }
    }
}

public enum ArtistSortOption: String, CaseIterable, Sendable {
    case name, dateAdded, sizeOnDisk, progress

    public var title: String {
        switch self {
        case .name: "Name"
        case .dateAdded: "Date Added"
        case .sizeOnDisk: "Size on Disk"
        case .progress: "Progress"
        }
    }
}

public enum ArtistFilter {
    /// Rows from one or more servers. The same artist on two servers sorts by server name next.
    public static func apply(_ rows: [Served<Artist>], query: String, filter: ArtistFilterOption, sort: ArtistSortOption) -> [Served<Artist>] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching = rows.filter { row in
            guard matches(row.item, filter) else { return false }
            guard !needle.isEmpty else { return true }
            return row.item.artistName.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
        return matching.sorted { lhs, rhs in
            if before(lhs.item, rhs.item, sort: sort) { return true }
            if before(rhs.item, lhs.item, sort: sort) { return false }
            return lhs.server.name.localizedStandardCompare(rhs.server.name) == .orderedAscending
        }
    }

    /// Have / wanted tracks, or nil without statistics or wanted tracks.
    public static func progress(_ artist: Artist) -> Double? {
        guard let stats = artist.statistics, stats.trackCount > 0 else { return nil }
        return Double(stats.trackFileCount) / Double(stats.trackCount)
    }

    static func before(_ lhs: Artist, _ rhs: Artist, sort: ArtistSortOption) -> Bool {
        switch sort {
        case .name: byName(lhs, rhs)
        case .dateAdded: ordered(lhs.added, rhs.added, ascending: false) ?? byName(lhs, rhs)
        case .sizeOnDisk: ordered(lhs.statistics?.sizeOnDisk, rhs.statistics?.sizeOnDisk, ascending: false) ?? byName(lhs, rhs)
        case .progress: ordered(progress(lhs), progress(rhs), ascending: false) ?? byName(lhs, rhs)
        }
    }

    static func matches(_ artist: Artist, _ filter: ArtistFilterOption) -> Bool {
        switch filter {
        case .all: true
        case .monitored: artist.monitored
        case .unmonitored: !artist.monitored
        case .continuing: artist.status == .continuing
        case .ended: artist.status == .ended
        case .missingTracks: artist.statistics.map { $0.trackFileCount < $0.trackCount } ?? false
        }
    }

    static func byName(_ lhs: Artist, _ rhs: Artist) -> Bool {
        (lhs.sortName ?? lhs.artistName).localizedStandardCompare(rhs.sortName ?? rhs.artistName) == .orderedAscending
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

/// Which colour an artist's progress bar gets, as Sonarr colours a series: green when an ended
/// artist is complete, blue when a continuing one is, red when monitored tracks are missing,
/// orange when unmonitored.
public enum ArtistProgressKind: Equatable, Sendable {
    case completeEnded, completeContinuing, missing, unmonitored

    public init(files: Int, total: Int, status: ArtistStatus, monitored: Bool) {
        if files >= total {
            self = status == .ended ? .completeEnded : .completeContinuing
        } else {
            self = monitored ? .missing : .unmonitored
        }
    }
}

/// Under an unmonitored artist an album can be unmonitored but not monitored, as in Lidarr.
public enum LidarrMonitorRules {
    public static func canToggle(monitored: Bool, artistMonitored: Bool) -> Bool {
        artistMonitored || monitored
    }

    public static func isEffectivelyMonitored(artist: Bool, album: Bool) -> Bool {
        artist && album
    }
}
