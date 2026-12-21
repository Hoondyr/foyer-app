import Foundation

/// What happened in one history event, shared by every service.
public enum HistoryEvent: Hashable, Sendable, CaseIterable {
    case grabbed, imported, downloadFailed, fileDeleted, fileMissing, fileRenamed, ignored, importIncomplete, retagged, unknown

    /// Maps a server's `eventType` (Sonarr, Radarr and Lidarr names) and, for deletions, `data.reason`.
    public init(serverValue: String, reason: String?) {
        switch serverValue.lowercased() {
        case "grabbed": self = .grabbed
        case "seriesfolderimported", "downloadfolderimported", "moviefolderimported",
             "trackfileimported", "artistfolderimported", "downloadimported": self = .imported
        case "downloadfailed": self = .downloadFailed
        case "episodefiledeleted", "moviefiledeleted", "trackfiledeleted": self = reason == "MissingFromDisk" ? .fileMissing : .fileDeleted
        case "episodefilerenamed", "moviefilerenamed", "trackfilerenamed": self = .fileRenamed
        case "albumimportincomplete": self = .importIncomplete
        case "trackfileretagged": self = .retagged
        case "downloadignored": self = .ignored
        default: self = .unknown
        }
    }

    public var label: String {
        switch self {
        case .grabbed: "Grabbed"
        case .imported: "Imported"
        case .downloadFailed: "Download Failed"
        case .fileDeleted: "File Deleted"
        case .fileMissing: "File Missing"
        case .fileRenamed: "File Renamed"
        case .ignored: "Ignored"
        case .importIncomplete: "Import Incomplete"
        case .retagged: "File Retagged"
        case .unknown: "Unknown"
        }
    }

    /// Shown in red, as the servers do.
    public var isFailure: Bool { self == .downloadFailed || self == .importIncomplete }

    /// Only a grab can be marked as failed.
    public var canMarkFailed: Bool { self == .grabbed }
}

/// The history filters the web UIs offer.
public enum HistoryFilter: String, CaseIterable, Sendable {
    case all, grabbed, imported, failed, deleted, renamed, ignored

    public var title: String {
        switch self {
        case .all: "All"
        case .grabbed: "Grabbed"
        case .imported: "Imported"
        case .failed: "Failed"
        case .deleted: "Deleted"
        case .renamed: "Renamed"
        case .ignored: "Ignored"
        }
    }
}

/// One label–value row in an event's details.
public struct HistoryDetail: Hashable, Sendable {
    public let label: String
    public let value: String

    public init(label: String, value: String) {
        self.label = label
        self.value = value
    }
}

/// One history event, from any service.
public struct HistoryItem: Identifiable, Hashable, Sendable {
    public let id: String
    /// The server's own history id, used to mark a grab as failed.
    public let serverID: Int
    public let event: HistoryEvent
    public let date: Date
    /// The series title, or the movie with its year.
    public let mediaTitle: String
    /// "S01E05 · Title" for an episode.
    public let episode: String?
    /// The release name.
    public let sourceTitle: String
    public let quality: String?
    /// The indexer for a grab, the download client otherwise.
    public let source: String?
    public let details: [HistoryDetail]
    public let instanceID: UUID
    public let kindID: String
    /// The series or movie id, for opening its screen.
    public let mediaID: Int?
    /// The series, movie or album art, when the history call included it (Home's Recently Added).
    public let poster: ImageSource?
    /// The download client's id, which ties an import to the queue item it came from.
    public let downloadID: String?

    public init(
        id: String, serverID: Int, event: HistoryEvent, date: Date, mediaTitle: String, episode: String?,
        sourceTitle: String, quality: String?, source: String?, details: [HistoryDetail],
        instanceID: UUID, kindID: String, mediaID: Int?, poster: ImageSource? = nil, downloadID: String? = nil
    ) {
        self.id = id
        self.serverID = serverID
        self.event = event
        self.date = date
        self.mediaTitle = mediaTitle
        self.episode = episode
        self.sourceTitle = sourceTitle
        self.quality = quality
        self.source = source
        self.details = details
        self.instanceID = instanceID
        self.kindID = kindID
        self.mediaID = mediaID
        self.poster = poster
        self.downloadID = downloadID
    }
}

/// One page of a server's history.
public struct HistoryPage: Sendable {
    public let items: [HistoryItem]
    public let totalRecords: Int

    public init(items: [HistoryItem], totalRecords: Int) {
        self.items = items
        self.totalRecords = totalRecords
    }
}

/// A service instance with a history.
public protocol HistorySource: Sendable {
    var instance: ServiceInstance { get }
    /// One page, newest first. Pages count from 1.
    func history(page: Int, pageSize: Int, filter: HistoryFilter) async throws(APIError) -> HistoryPage
    /// Marks a grab as failed: the server blocklists the release.
    func markFailed(_ item: HistoryItem) async throws(APIError)
}
