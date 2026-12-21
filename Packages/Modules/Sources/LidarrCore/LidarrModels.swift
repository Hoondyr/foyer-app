import Core
import Foundation
import LibraryManagerCore

public enum ArtistStatus: String, LenientEnum {
    case continuing, ended, unknown
}

public struct ArtistStatistics: Decodable, Hashable, Sendable {
    public let albumCount: Int
    public let trackFileCount: Int
    public let trackCount: Int
    public let totalTrackCount: Int
    public let sizeOnDisk: Int64

    public init(albumCount: Int = 0, trackFileCount: Int, trackCount: Int, totalTrackCount: Int = 0, sizeOnDisk: Int64 = 0) {
        self.albumCount = albumCount
        self.trackFileCount = trackFileCount
        self.trackCount = trackCount
        self.totalTrackCount = totalTrackCount
        self.sizeOnDisk = sizeOnDisk
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        albumCount = try c.decodeIfPresent(Int.self, forKey: .albumCount) ?? 0
        trackFileCount = try c.decodeIfPresent(Int.self, forKey: .trackFileCount) ?? 0
        trackCount = try c.decodeIfPresent(Int.self, forKey: .trackCount) ?? 0
        totalTrackCount = try c.decodeIfPresent(Int.self, forKey: .totalTrackCount) ?? 0
        sizeOnDisk = try c.decodeIfPresent(Int64.self, forKey: .sizeOnDisk) ?? 0
    }

    private enum CodingKeys: String, CodingKey { case albumCount, trackFileCount, trackCount, totalTrackCount, sizeOnDisk }
}

/// Whether albums Lidarr finds later start monitored.
public enum NewAlbumMonitoring: String, CaseIterable, Sendable {
    case all, none, new

    public var title: String {
        switch self {
        case .all: "All Albums"
        case .none: "None"
        case .new: "New Albums"
        }
    }
}

public struct Artist: Decodable, Identifiable, Hashable, Sendable {
    public var id: Int
    public var artistName: String
    public var sortName: String?
    public var status: ArtistStatus
    public var overview: String?
    public var artistType: String?
    public var disambiguation: String?
    public var images: [MediaImage]
    public var path: String?
    public var qualityProfileId: Int
    public var metadataProfileId: Int
    public var monitored: Bool
    public var monitorNewItems: NewAlbumMonitoring
    public var genres: [String]
    public var tags: [Int]
    public var added: Date?
    public var statistics: ArtistStatistics?
    public var foreignArtistId: String?
    /// The newest released album (Lidarr's `lastAlbum`), kept only for its art.
    public var lastAlbum: AlbumArt?

    public init(
        id: Int, artistName: String, sortName: String? = nil, status: ArtistStatus = .continuing, overview: String? = nil,
        artistType: String? = nil, disambiguation: String? = nil, images: [MediaImage] = [], path: String? = nil,
        qualityProfileId: Int = 1, metadataProfileId: Int = 1, monitored: Bool = true, monitorNewItems: NewAlbumMonitoring = .all,
        genres: [String] = [], tags: [Int] = [], added: Date? = nil, statistics: ArtistStatistics? = nil, foreignArtistId: String? = nil,
        lastAlbum: AlbumArt? = nil
    ) {
        self.id = id
        self.artistName = artistName
        self.sortName = sortName
        self.status = status
        self.overview = overview
        self.artistType = artistType
        self.disambiguation = disambiguation
        self.images = images
        self.path = path
        self.qualityProfileId = qualityProfileId
        self.metadataProfileId = metadataProfileId
        self.monitored = monitored
        self.monitorNewItems = monitorNewItems
        self.genres = genres
        self.tags = tags
        self.added = added
        self.statistics = statistics
        self.foreignArtistId = foreignArtistId
        self.lastAlbum = lastAlbum
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        artistName = try c.decodeIfPresent(String.self, forKey: .artistName) ?? "Unknown Artist"
        sortName = try? c.decodeIfPresent(String.self, forKey: .sortName)
        status = (try? c.decodeIfPresent(ArtistStatus.self, forKey: .status)) ?? .unknown
        overview = try? c.decodeIfPresent(String.self, forKey: .overview)
        artistType = try? c.decodeIfPresent(String.self, forKey: .artistType)
        disambiguation = try? c.decodeIfPresent(String.self, forKey: .disambiguation)
        images = (try? c.decodeArray(MediaImage.self, forKey: .images)) ?? []
        path = try? c.decodeIfPresent(String.self, forKey: .path)
        qualityProfileId = (try? c.decodeIfPresent(Int.self, forKey: .qualityProfileId)) ?? 0
        metadataProfileId = (try? c.decodeIfPresent(Int.self, forKey: .metadataProfileId)) ?? 0
        monitored = (try? c.decodeIfPresent(Bool.self, forKey: .monitored)) ?? false
        monitorNewItems = (try? c.decodeIfPresent(String.self, forKey: .monitorNewItems)).flatMap(NewAlbumMonitoring.init(rawValue:)) ?? .all
        genres = (try? c.decodeArray(String.self, forKey: .genres)) ?? []
        tags = (try? c.decodeArray(Int.self, forKey: .tags)) ?? []
        added = try? c.decodeIfPresent(Date.self, forKey: .added)
        statistics = try? c.decodeIfPresent(ArtistStatistics.self, forKey: .statistics)
        foreignArtistId = try? c.decodeIfPresent(String.self, forKey: .foreignArtistId)
        lastAlbum = try? c.decodeIfPresent(AlbumArt.self, forKey: .lastAlbum)
    }

    private enum CodingKeys: String, CodingKey {
        case id, artistName, sortName, status, overview, artistType, disambiguation, images, path
        case qualityProfileId, metadataProfileId, monitored, monitorNewItems, genres, tags, added, statistics, foreignArtistId, lastAlbum
    }
}

/// An album's art and MusicBrainz id, without the rest of the album.
public struct AlbumArt: Decodable, Hashable, Sendable {
    public var foreignAlbumId: String?
    public var images: [MediaImage]

    public init(foreignAlbumId: String? = nil, images: [MediaImage] = []) {
        self.foreignAlbumId = foreignAlbumId
        self.images = images
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        foreignAlbumId = try? c.decodeIfPresent(String.self, forKey: .foreignAlbumId)
        images = (try? c.decodeArray(MediaImage.self, forKey: .images)) ?? []
    }

    private enum CodingKeys: String, CodingKey { case foreignAlbumId, images }
}

/// How the artist screen groups albums, in Lidarr's primary album types.
public enum AlbumGroup: Int, CaseIterable, Comparable, Sendable {
    case album, ep, single, broadcast, other

    public init(albumType: String?) {
        switch albumType?.lowercased() {
        case "album": self = .album
        case "ep": self = .ep
        case "single": self = .single
        case "broadcast": self = .broadcast
        default: self = .other
        }
    }

    public var title: String {
        switch self {
        case .album: "Albums"
        case .ep: "EPs"
        case .single: "Singles"
        case .broadcast: "Broadcasts"
        case .other: "Other"
        }
    }

    public static func < (lhs: AlbumGroup, rhs: AlbumGroup) -> Bool { lhs.rawValue < rhs.rawValue }
}

public struct AlbumStatistics: Decodable, Hashable, Sendable {
    public let trackFileCount: Int
    public let trackCount: Int
    public let totalTrackCount: Int
    public let sizeOnDisk: Int64

    public init(trackFileCount: Int, trackCount: Int, totalTrackCount: Int = 0, sizeOnDisk: Int64 = 0) {
        self.trackFileCount = trackFileCount
        self.trackCount = trackCount
        self.totalTrackCount = totalTrackCount
        self.sizeOnDisk = sizeOnDisk
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        trackFileCount = try c.decodeIfPresent(Int.self, forKey: .trackFileCount) ?? 0
        trackCount = try c.decodeIfPresent(Int.self, forKey: .trackCount) ?? 0
        totalTrackCount = try c.decodeIfPresent(Int.self, forKey: .totalTrackCount) ?? 0
        sizeOnDisk = try c.decodeIfPresent(Int64.self, forKey: .sizeOnDisk) ?? 0
    }

    private enum CodingKeys: String, CodingKey { case trackFileCount, trackCount, totalTrackCount, sizeOnDisk }

    /// Every wanted track has a file (and there is at least one).
    public var isComplete: Bool { trackCount > 0 && trackFileCount >= trackCount }
}

public struct Album: Decodable, Identifiable, Hashable, Sendable {
    public var id: Int
    public var title: String
    public var disambiguation: String?
    public var artistId: Int
    public var foreignAlbumId: String?
    public var monitored: Bool
    public var albumType: String?
    public var secondaryTypes: [String]
    public var releaseDate: Date?
    /// Milliseconds.
    public var duration: Int?
    public var images: [MediaImage]
    public var statistics: AlbumStatistics?
    public var artist: Artist?

    public init(
        id: Int, title: String, disambiguation: String? = nil, artistId: Int, foreignAlbumId: String? = nil, monitored: Bool = true,
        albumType: String? = "Album", secondaryTypes: [String] = [], releaseDate: Date? = nil, duration: Int? = nil,
        images: [MediaImage] = [], statistics: AlbumStatistics? = nil, artist: Artist? = nil
    ) {
        self.id = id
        self.title = title
        self.disambiguation = disambiguation
        self.artistId = artistId
        self.foreignAlbumId = foreignAlbumId
        self.monitored = monitored
        self.albumType = albumType
        self.secondaryTypes = secondaryTypes
        self.releaseDate = releaseDate
        self.duration = duration
        self.images = images
        self.statistics = statistics
        self.artist = artist
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "Unknown Album"
        disambiguation = try? c.decodeIfPresent(String.self, forKey: .disambiguation)
        artistId = (try? c.decodeIfPresent(Int.self, forKey: .artistId)) ?? 0
        foreignAlbumId = try? c.decodeIfPresent(String.self, forKey: .foreignAlbumId)
        monitored = (try? c.decodeIfPresent(Bool.self, forKey: .monitored)) ?? false
        albumType = try? c.decodeIfPresent(String.self, forKey: .albumType)
        secondaryTypes = (try? c.decodeArray(String.self, forKey: .secondaryTypes)) ?? []
        releaseDate = try? c.decodeIfPresent(Date.self, forKey: .releaseDate)
        duration = try? c.decodeIfPresent(Int.self, forKey: .duration)
        images = (try? c.decodeArray(MediaImage.self, forKey: .images)) ?? []
        statistics = try? c.decodeIfPresent(AlbumStatistics.self, forKey: .statistics)
        artist = try? c.decodeIfPresent(Artist.self, forKey: .artist)
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, disambiguation, artistId, foreignAlbumId, monitored, albumType, secondaryTypes
        case releaseDate, duration, images, statistics, artist
    }

    public var group: AlbumGroup { AlbumGroup(albumType: albumType) }
}

public struct Track: Decodable, Identifiable, Hashable, Sendable {
    public var id: Int
    public var albumId: Int
    public var trackFileId: Int?
    /// As the server numbers it, which may be "A1" for vinyl.
    public var trackNumber: String?
    public var absoluteTrackNumber: Int?
    public var mediumNumber: Int
    public var title: String?
    /// Milliseconds.
    public var duration: Int?
    public var hasFile: Bool

    public init(
        id: Int, albumId: Int, trackFileId: Int? = nil, trackNumber: String? = nil, absoluteTrackNumber: Int? = nil,
        mediumNumber: Int = 1, title: String? = nil, duration: Int? = nil, hasFile: Bool = false
    ) {
        self.id = id
        self.albumId = albumId
        self.trackFileId = trackFileId
        self.trackNumber = trackNumber
        self.absoluteTrackNumber = absoluteTrackNumber
        self.mediumNumber = mediumNumber
        self.title = title
        self.duration = duration
        self.hasFile = hasFile
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        albumId = (try? c.decodeIfPresent(Int.self, forKey: .albumId)) ?? 0
        let fileID = try? c.decodeIfPresent(Int.self, forKey: .trackFileId)
        trackFileId = (fileID ?? 0) > 0 ? fileID : nil
        trackNumber = try? c.decodeIfPresent(String.self, forKey: .trackNumber)
        absoluteTrackNumber = try? c.decodeIfPresent(Int.self, forKey: .absoluteTrackNumber)
        mediumNumber = (try? c.decodeIfPresent(Int.self, forKey: .mediumNumber)) ?? 1
        title = try? c.decodeIfPresent(String.self, forKey: .title)
        duration = try? c.decodeIfPresent(Int.self, forKey: .duration)
        hasFile = (try? c.decodeIfPresent(Bool.self, forKey: .hasFile)) ?? false
    }

    private enum CodingKeys: String, CodingKey {
        case id, albumId, trackFileId, trackNumber, absoluteTrackNumber, mediumNumber, title, duration, hasFile
    }
}

public struct MetadataProfile: Codable, Identifiable, Hashable, Sendable {
    public let id: Int
    public let name: String

    public init(id: Int, name: String) {
        self.id = id
        self.name = name
    }
}

public struct LidarrQueueRecord: Decodable, Identifiable, Sendable {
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
    public let artistId: Int?
    /// What the download is for; missing when the server couldn't match it.
    public let albumId: Int?
    public let artist: Artist?
    public let album: Album?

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
        artistId = try c.decodeIfPresent(Int.self, forKey: .artistId)
        albumId = try c.decodeIfPresent(Int.self, forKey: .albumId)
        artist = try? c.decodeIfPresent(Artist.self, forKey: .artist)
        album = try? c.decodeIfPresent(Album.self, forKey: .album)
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, status, trackedDownloadState, size, sizeleft, timeleft, errorMessage, statusMessages, downloadId, artistId, albumId, artist, album
    }
}

/// An artist search result. Keeps the raw JSON so adding can send it back complete.
public struct ArtistLookup: Identifiable, Sendable {
    public let raw: JSONValue
    public let artistName: String
    public let disambiguation: String?
    public let artistType: String?
    public let overview: String?
    public let images: [MediaImage]
    public let foreignArtistId: String
    /// The library id when this artist is already added.
    public let existingID: Int?
    public var id: String { foreignArtistId }

    init(raw: JSONValue) throws {
        struct Fields: Decodable {
            let artistName: String
            let disambiguation: String?
            let artistType: String?
            let overview: String?
            let images: [MediaImage]?
            let foreignArtistId: String
            let id: Int?
        }
        let fields = try raw.decode(Fields.self)
        self.raw = raw
        artistName = fields.artistName
        disambiguation = fields.disambiguation.flatMap { $0.isEmpty ? nil : $0 }
        artistType = fields.artistType
        overview = fields.overview
        images = fields.images ?? []
        foreignArtistId = fields.foreignArtistId
        existingID = (fields.id ?? 0) > 0 ? fields.id : nil
    }
}

/// Which albums to monitor when adding an artist.
public enum AlbumMonitorOption: String, CaseIterable, Sendable {
    case all, future, missing, existing, latest, first, none

    public var title: String {
        switch self {
        case .all: "All Albums"
        case .future: "Future Albums"
        case .missing: "Missing Albums"
        case .existing: "Existing Albums"
        case .latest: "Latest Album"
        case .first: "First Album"
        case .none: "None"
        }
    }
}

/// "42 min" or "1 h 12 min" for an album's length in milliseconds.
public func albumDuration(_ milliseconds: Int?) -> String? {
    guard let milliseconds, milliseconds > 0 else { return nil }
    let minutes = Int((Double(milliseconds) / 60_000).rounded())
    return minutes >= 60 ? "\(minutes / 60) h \(minutes % 60) min" : "\(minutes) min"
}

/// "3:07" for a track's length in milliseconds.
public func trackDuration(_ milliseconds: Int?) -> String? {
    guard let milliseconds, milliseconds > 0 else { return nil }
    let seconds = milliseconds / 1000
    return "\(seconds / 60):" + String(format: "%02d", seconds % 60)
}
