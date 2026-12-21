import Foundation

public enum ReleaseSortField: String, CaseIterable, Identifiable, Sendable {
    case standard, score, quality, size, bitrate, seeders, age, indexer, title

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .standard: "Default"
        case .score: "Score"
        case .quality: "Quality"
        case .size: "Size"
        case .bitrate: "Bitrate"
        case .seeders: "Seeders"
        case .age: "Age"
        case .indexer: "Indexer"
        case .title: "Title"
        }
    }

    /// The direction a user usually wants first: biggest first, newest first, A to Z.
    public var defaultDescending: Bool {
        switch self {
        case .standard, .score, .quality, .size, .bitrate, .seeders: true
        case .age, .indexer, .title: false
        }
    }
}

/// What to show. Empty sets mean "any".
public struct ReleaseFilter: Equatable, Sendable {
    public var indexers: Set<String> = []
    public var qualities: Set<String> = []
    public var languages: Set<String> = []
    public var protocols: Set<ReleaseProtocol> = []
    public var hideRejected = false
    public var minimumSeeders = 0

    public static let none = ReleaseFilter()

    public var activeCount: Int {
        [!indexers.isEmpty, !qualities.isEmpty, !languages.isEmpty, !protocols.isEmpty, hideRejected, minimumSeeders > 0]
            .filter { $0 }.count
    }

    func matches(_ release: Release) -> Bool {
        if !indexers.isEmpty, !indexers.contains(release.indexer) { return false }
        if !qualities.isEmpty, !qualities.contains(release.qualityName) { return false }
        if !languages.isEmpty, languages.isDisjoint(with: release.languages) { return false }
        if !protocols.isEmpty, !protocols.contains(release.protocol) { return false }
        if hideRejected, release.rejected { return false }
        if minimumSeeders > 0, release.protocol == .torrent, (release.seeders ?? 0) < minimumSeeders { return false }
        return true
    }
}

public struct FilterOption: Identifiable, Hashable, Sendable {
    public var id: String { value }
    public let value: String
    public let count: Int

    public init(value: String, count: Int) {
        self.value = value
        self.count = count
    }
}

public enum ReleaseEmptyReason: Equatable, Sendable {
    case noResults, noMatches
}

/// The results of one interactive search, with the filtering and sorting the screen offers.
public struct ReleaseList: Sendable {
    public let releases: [Release]
    public let runtimeMinutes: Int?
    public let seasonEpisodeCount: Int?

    public init(releases: [Release], runtimeMinutes: Int?, seasonEpisodeCount: Int? = nil) {
        self.releases = releases
        self.runtimeMinutes = runtimeMinutes
        self.seasonEpisodeCount = seasonEpisodeCount
    }

    public var totalCount: Int { releases.count }
    public var rejectedCount: Int { releases.filter(\.rejected).count }

    public var indexerOptions: [FilterOption] { Self.options(releases.map { [$0.indexer] }) }
    public var qualityOptions: [FilterOption] { Self.options(releases.map { [$0.qualityName] }) }
    public var languageOptions: [FilterOption] { Self.options(releases.map(\.languages)) }

    /// Estimated average bitrate in megabits per second, from size and runtime.
    public func bitrateMbps(_ release: Release) -> Double? {
        guard let runtimeMinutes, runtimeMinutes > 0, release.size > 0 else { return nil }
        var episodes = max(release.episodeCount, 1)
        if release.fullSeason, episodes == 1, let seasonEpisodeCount, seasonEpisodeCount > 1 { episodes = seasonEpisodeCount }
        let seconds = Double(runtimeMinutes * 60 * episodes)
        return Double(release.size) * 8 / seconds / 1_000_000
    }

    public func visible(filter: ReleaseFilter, sortField: ReleaseSortField, descending: Bool) -> [Release] {
        let defaultOrder = releases.sorted(by: Self.standardOrder)
        let kept = defaultOrder.filter(filter.matches)
        guard sortField != .standard else { return descending ? kept : kept.reversed() }
        // Stable sort on top of the default order, so ties keep it.
        return kept.enumerated().sorted { lhs, rhs in
            switch compare(lhs.element, rhs.element, by: sortField) {
            case .orderedAscending: return !descending
            case .orderedDescending: return descending
            case .orderedSame: return lhs.offset < rhs.offset
            }
        }.map(\.element)
    }

    public static func emptyReason(filtered: [Release], all: [Release]) -> ReleaseEmptyReason? {
        guard filtered.isEmpty else { return nil }
        return all.isEmpty ? .noResults : .noMatches
    }

    static func standardOrder(_ lhs: Release, _ rhs: Release) -> Bool {
        if lhs.rejected != rhs.rejected { return !lhs.rejected }
        if lhs.customFormatScore != rhs.customFormatScore { return lhs.customFormatScore > rhs.customFormatScore }
        if lhs.qualityWeight != rhs.qualityWeight { return lhs.qualityWeight > rhs.qualityWeight }
        return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
    }

    private func compare(_ lhs: Release, _ rhs: Release, by field: ReleaseSortField) -> ComparisonResult {
        func order<T: Comparable>(_ a: T, _ b: T) -> ComparisonResult { a < b ? .orderedAscending : a > b ? .orderedDescending : .orderedSame }
        switch field {
        case .standard: return .orderedSame
        case .score: return order(lhs.customFormatScore, rhs.customFormatScore)
        case .quality: return order(lhs.qualityWeight, rhs.qualityWeight)
        case .size: return order(lhs.size, rhs.size)
        case .bitrate: return order(bitrateMbps(lhs) ?? 0, bitrateMbps(rhs) ?? 0)
        case .seeders: return order(lhs.seeders ?? -1, rhs.seeders ?? -1)
        case .age: return order(lhs.ageHours, rhs.ageHours)
        case .indexer: return lhs.indexer.localizedStandardCompare(rhs.indexer)
        case .title: return lhs.title.localizedStandardCompare(rhs.title)
        }
    }

    private static func options(_ values: [[String]]) -> [FilterOption] {
        var counts: [String: Int] = [:]
        for list in values { for value in Set(list) { counts[value, default: 0] += 1 } }
        return counts.map { FilterOption(value: $0.key, count: $0.value) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.value.localizedStandardCompare($1.value) == .orderedAscending }
    }
}
