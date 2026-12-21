import Core
import Foundation
import LibraryManagerCore

public enum SeriesStatus: String, LenientEnum {
    case continuing, ended, upcoming, deleted, unknown
}

public struct SeriesStatistics: Decodable, Hashable, Sendable {
    public let episodeFileCount: Int
    public let episodeCount: Int
    public let totalEpisodeCount: Int
    public let sizeOnDisk: Int64
    public let percentOfEpisodes: Double

    public init(episodeFileCount: Int, episodeCount: Int, totalEpisodeCount: Int, sizeOnDisk: Int64, percentOfEpisodes: Double) {
        self.episodeFileCount = episodeFileCount
        self.episodeCount = episodeCount
        self.totalEpisodeCount = totalEpisodeCount
        self.sizeOnDisk = sizeOnDisk
        self.percentOfEpisodes = percentOfEpisodes
    }
}

public struct SeasonStatistics: Decodable, Hashable, Sendable {
    public let episodeFileCount: Int
    public let episodeCount: Int
    public let totalEpisodeCount: Int
    public let sizeOnDisk: Int64

    public init(episodeFileCount: Int, episodeCount: Int, totalEpisodeCount: Int, sizeOnDisk: Int64) {
        self.episodeFileCount = episodeFileCount
        self.episodeCount = episodeCount
        self.totalEpisodeCount = totalEpisodeCount
        self.sizeOnDisk = sizeOnDisk
    }
}

public struct Season: Decodable, Hashable, Sendable {
    public var seasonNumber: Int
    public var monitored: Bool
    public var statistics: SeasonStatistics?

    public init(seasonNumber: Int, monitored: Bool, statistics: SeasonStatistics? = nil) {
        self.seasonNumber = seasonNumber
        self.monitored = monitored
        self.statistics = statistics
    }
}

public struct Series: Decodable, Identifiable, Hashable, Sendable {
    public var id: Int
    public var title: String
    public var sortTitle: String?
    public var year: Int?
    public var status: SeriesStatus
    public var overview: String?
    public var network: String?
    public var images: [MediaImage]
    public var seasons: [Season]
    public var monitored: Bool
    public var qualityProfileId: Int
    public var statistics: SeriesStatistics?
    public var tvdbId: Int?
    public var added: Date?
    public var nextAiring: Date?
    /// Minutes per episode.
    public var runtime: Int?
    public var path: String?
    public var seriesType: SeriesType
    public var seasonFolder: Bool
    public var tags: [Int]
    public var titleSlug: String?
    public var monitorNewItems: NewSeasonMonitoring

    public init(
        id: Int, title: String, sortTitle: String? = nil, year: Int? = nil, status: SeriesStatus = .continuing,
        overview: String? = nil, network: String? = nil, images: [MediaImage] = [], seasons: [Season] = [],
        monitored: Bool = true, qualityProfileId: Int = 1, statistics: SeriesStatistics? = nil,
        tvdbId: Int? = nil, added: Date? = nil, nextAiring: Date? = nil, path: String? = nil,
        seriesType: SeriesType = .standard, seasonFolder: Bool = true, tags: [Int] = [], titleSlug: String? = nil,
        monitorNewItems: NewSeasonMonitoring = .all
    ) {
        self.id = id
        self.title = title
        self.sortTitle = sortTitle
        self.year = year
        self.status = status
        self.overview = overview
        self.network = network
        self.images = images
        self.seasons = seasons
        self.monitored = monitored
        self.qualityProfileId = qualityProfileId
        self.statistics = statistics
        self.tvdbId = tvdbId
        self.added = added
        self.nextAiring = nextAiring
        self.path = path
        self.seriesType = seriesType
        self.seasonFolder = seasonFolder
        self.tags = tags
        self.titleSlug = titleSlug
        self.monitorNewItems = monitorNewItems
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        path = try? c.decodeIfPresent(String.self, forKey: .path)
        seriesType = (try? c.decodeIfPresent(String.self, forKey: .seriesType)).flatMap(SeriesType.init(rawValue:)) ?? .standard
        seasonFolder = (try? c.decodeIfPresent(Bool.self, forKey: .seasonFolder)) ?? true
        tags = (try? c.decodeIfPresent([Int].self, forKey: .tags)) ?? []
        titleSlug = try? c.decodeIfPresent(String.self, forKey: .titleSlug)
        monitorNewItems = (try? c.decodeIfPresent(String.self, forKey: .monitorNewItems)).flatMap(NewSeasonMonitoring.init(rawValue:)) ?? .all
        sortTitle = try c.decodeIfPresent(String.self, forKey: .sortTitle)
        year = try c.decodeIfPresent(Int.self, forKey: .year)
        status = try c.decodeIfPresent(SeriesStatus.self, forKey: .status) ?? .unknown
        overview = try c.decodeIfPresent(String.self, forKey: .overview)
        network = try c.decodeIfPresent(String.self, forKey: .network)
        images = try c.decodeArray(MediaImage.self, forKey: .images)
        seasons = try c.decodeArray(Season.self, forKey: .seasons)
        monitored = try c.decodeIfPresent(Bool.self, forKey: .monitored) ?? false
        qualityProfileId = try c.decodeIfPresent(Int.self, forKey: .qualityProfileId) ?? 0
        statistics = try c.decodeIfPresent(SeriesStatistics.self, forKey: .statistics)
        tvdbId = try c.decodeIfPresent(Int.self, forKey: .tvdbId)
        added = try c.decodeIfPresent(Date.self, forKey: .added)
        nextAiring = try c.decodeIfPresent(Date.self, forKey: .nextAiring)
        runtime = try c.decodeIfPresent(Int.self, forKey: .runtime)
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, sortTitle, year, status, overview, network, images, seasons, monitored
        case qualityProfileId, statistics, tvdbId, added, nextAiring, runtime
        case path, seriesType, seasonFolder, tags, titleSlug, monitorNewItems
    }
}

/// How Sonarr numbers and searches a series.
public enum SeriesType: String, CaseIterable, Sendable {
    case standard, daily, anime

    public var title: String { rawValue.capitalized }
}

/// Whether seasons added later start monitored.
public enum NewSeasonMonitoring: String, CaseIterable, Sendable {
    case all, none

    public var title: String { self == .all ? "All" : "None" }
}

public struct Episode: Decodable, Identifiable, Hashable, Sendable {
    public var id: Int
    public var seriesId: Int
    public var seasonNumber: Int
    public var episodeNumber: Int
    public var title: String?
    public var airDateUtc: Date?
    public var hasFile: Bool
    public var monitored: Bool
    public var episodeFileId: Int?
    public var overview: String?
    public var series: Series?

    public init(
        id: Int, seriesId: Int, seasonNumber: Int, episodeNumber: Int, title: String? = nil,
        airDateUtc: Date? = nil, hasFile: Bool = false, monitored: Bool = true,
        episodeFileId: Int? = nil, overview: String? = nil, series: Series? = nil
    ) {
        self.id = id
        self.seriesId = seriesId
        self.seasonNumber = seasonNumber
        self.episodeNumber = episodeNumber
        self.title = title
        self.airDateUtc = airDateUtc
        self.hasFile = hasFile
        self.monitored = monitored
        self.episodeFileId = episodeFileId
        self.overview = overview
        self.series = series
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        seriesId = try c.decodeIfPresent(Int.self, forKey: .seriesId) ?? 0
        seasonNumber = try c.decodeIfPresent(Int.self, forKey: .seasonNumber) ?? 0
        episodeNumber = try c.decodeIfPresent(Int.self, forKey: .episodeNumber) ?? 0
        title = try c.decodeIfPresent(String.self, forKey: .title)
        airDateUtc = try c.decodeIfPresent(Date.self, forKey: .airDateUtc)
        hasFile = try c.decodeIfPresent(Bool.self, forKey: .hasFile) ?? false
        monitored = try c.decodeIfPresent(Bool.self, forKey: .monitored) ?? false
        let fileID = try c.decodeIfPresent(Int.self, forKey: .episodeFileId)
        episodeFileId = (fileID ?? 0) > 0 ? fileID : nil
        overview = try c.decodeIfPresent(String.self, forKey: .overview)
        series = try c.decodeIfPresent(Series.self, forKey: .series)
    }

    private enum CodingKeys: String, CodingKey {
        case id, seriesId, seasonNumber, episodeNumber, title, airDateUtc, hasFile, monitored, episodeFileId, overview, series
    }
}

public typealias EpisodeFile = MediaFile

public struct SonarrQueueRecord: Decodable, Identifiable, Sendable {
    public let id: Int
    public let title: String?
    public let status: String?
    public let trackedDownloadState: String?
    public let size: Double
    public let sizeleft: Double
    public let timeleft: String?
    public let errorMessage: String?
    public let statusMessages: [QueueStatusMessage]
    public let downloadId: String?
    public let seriesId: Int?
    /// What the download is for; missing when the server couldn't match it.
    public let episodeId: Int?
    public let series: Series?
    public let episode: Episode?

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        status = try c.decodeIfPresent(String.self, forKey: .status)
        trackedDownloadState = try c.decodeIfPresent(String.self, forKey: .trackedDownloadState)
        size = try c.decodeIfPresent(Double.self, forKey: .size) ?? 0
        sizeleft = try c.decodeIfPresent(Double.self, forKey: .sizeleft) ?? 0
        timeleft = try c.decodeIfPresent(String.self, forKey: .timeleft)
        errorMessage = try c.decodeIfPresent(String.self, forKey: .errorMessage)
        statusMessages = try c.decodeArray(QueueStatusMessage.self, forKey: .statusMessages)
        downloadId = try c.decodeIfPresent(String.self, forKey: .downloadId)
        seriesId = try c.decodeIfPresent(Int.self, forKey: .seriesId)
        episodeId = try c.decodeIfPresent(Int.self, forKey: .episodeId)
        series = try c.decodeIfPresent(Series.self, forKey: .series)
        episode = try c.decodeIfPresent(Episode.self, forKey: .episode)
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, status, trackedDownloadState, size, sizeleft, timeleft, errorMessage, statusMessages, downloadId, seriesId, episodeId, series, episode
    }
}

/// A search result. Keeps the raw JSON so adding can send it back complete.
public struct SeriesLookup: Identifiable, Sendable {
    public let raw: JSONValue
    public let title: String
    public let year: Int?
    public let overview: String?
    public let images: [MediaImage]
    public let tvdbId: Int
    /// The library id when this series is already added.
    public let existingID: Int?
    public var id: Int { tvdbId }

    init(raw: JSONValue) throws {
        struct Fields: Decodable {
            let title: String
            let year: Int?
            let overview: String?
            let images: [MediaImage]?
            let tvdbId: Int
            let id: Int?
        }
        let fields = try raw.decode(Fields.self)
        self.raw = raw
        title = fields.title
        year = fields.year
        overview = fields.overview
        images = fields.images ?? []
        tvdbId = fields.tvdbId
        existingID = (fields.id ?? 0) > 0 ? fields.id : nil
    }
}

/// Which episodes to monitor when adding a series.
public enum MonitorOption: String, CaseIterable, Sendable {
    case all, future, missing, existing, firstSeason, lastSeason, pilot, none
}
