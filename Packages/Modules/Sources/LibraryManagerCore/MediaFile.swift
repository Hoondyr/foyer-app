import Core
import Foundation

/// A file's quality revision: a higher version means a Proper, `isRepack` a Repack.
public struct FileRevision: Decodable, Hashable, Sendable {
    public var version: Int
    public var real: Int
    public var isRepack: Bool

    public init(version: Int = 1, real: Int = 0, isRepack: Bool = false) {
        self.version = version
        self.real = real
        self.isRepack = isRepack
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        real = try c.decodeIfPresent(Int.self, forKey: .real) ?? 0
        isRepack = try c.decodeIfPresent(Bool.self, forKey: .isRepack) ?? false
    }

    private enum CodingKeys: String, CodingKey { case version, real, isRepack }
}

/// How Sonarr matched an episode file to episodes.
public enum FileReleaseType: String, LenientEnum {
    case singleEpisode, multiEpisode, seasonPack, unknown

    public var title: String? {
        switch self {
        case .singleEpisode: "Single Episode"
        case .multiEpisode: "Multi-Episode"
        case .seasonPack: "Season Pack"
        case .unknown: nil
        }
    }
}

/// What the server read from the file itself. Empty strings are treated as missing.
public struct MediaInfo: Decodable, Hashable, Sendable {
    public var videoCodec: String?
    public var resolution: String?
    public var videoDynamicRange: String?
    public var videoDynamicRangeType: String?
    public var audioCodec: String?
    public var audioLanguages: String?
    public var subtitles: String?
    public var runTime: String?
    public var scanType: String?
    public var audioChannels: Double?
    public var audioBitrate: Int?
    public var videoBitrate: Int?
    public var videoBitDepth: Int?
    public var audioStreamCount: Int?
    public var videoFps: Double?
    /// Lidarr sends its audio facts as ready-made text: "1411 kbps", "16bit", "44.1kHz".
    public var audioBitrateText: String?
    public var audioBits: String?
    public var audioSampleRate: String?

    public init(
        videoCodec: String? = nil, resolution: String? = nil, videoDynamicRange: String? = nil, videoDynamicRangeType: String? = nil,
        audioCodec: String? = nil, audioLanguages: String? = nil, subtitles: String? = nil, runTime: String? = nil,
        scanType: String? = nil, audioChannels: Double? = nil, audioBitrate: Int? = nil, videoBitrate: Int? = nil,
        videoBitDepth: Int? = nil, audioStreamCount: Int? = nil, videoFps: Double? = nil
    ) {
        self.videoCodec = videoCodec
        self.resolution = resolution
        self.videoDynamicRange = videoDynamicRange
        self.videoDynamicRangeType = videoDynamicRangeType
        self.audioCodec = audioCodec
        self.audioLanguages = audioLanguages
        self.subtitles = subtitles
        self.runTime = runTime
        self.scanType = scanType
        self.audioChannels = audioChannels
        self.audioBitrate = audioBitrate
        self.videoBitrate = videoBitrate
        self.videoBitDepth = videoBitDepth
        self.audioStreamCount = audioStreamCount
        self.videoFps = videoFps
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) -> String? {
            guard let value = try? c.decodeIfPresent(String.self, forKey: key) else { return nil }
            let trimmed = value.trimmingCharacters(in: .whitespaces)
            return trimmed.isEmpty ? nil : trimmed
        }
        func whole(_ key: CodingKeys) -> Int? {
            (try? c.decodeIfPresent(Double.self, forKey: key)).map { Int($0) }
        }
        videoCodec = text(.videoCodec)
        resolution = text(.resolution)
        videoDynamicRange = text(.videoDynamicRange)
        videoDynamicRangeType = text(.videoDynamicRangeType)
        audioCodec = text(.audioCodec)
        audioLanguages = text(.audioLanguages)
        subtitles = text(.subtitles)
        runTime = text(.runTime)
        scanType = text(.scanType)
        audioChannels = try? c.decodeIfPresent(Double.self, forKey: .audioChannels)
        audioBitrate = whole(.audioBitrate)
        videoBitrate = whole(.videoBitrate)
        videoBitDepth = whole(.videoBitDepth)
        audioStreamCount = whole(.audioStreamCount)
        videoFps = try? c.decodeIfPresent(Double.self, forKey: .videoFps)
        // Lidarr sends "0 kbps", "0bit" or "0kHz" when it couldn't read the value.
        func audio(_ key: CodingKeys) -> String? {
            guard let value = text(key) else { return nil }
            return Double(value.prefix { $0.isNumber || $0 == "." }) == 0 ? nil : value
        }
        audioBitrateText = audio(.audioBitRate)
        audioBits = audio(.audioBits)
        audioSampleRate = audio(.audioSampleRate)
    }

    private enum CodingKeys: String, CodingKey {
        case videoCodec, resolution, videoDynamicRange, videoDynamicRangeType, audioCodec, audioLanguages, subtitles
        case runTime, scanType, audioChannels, audioBitrate, videoBitrate, videoBitDepth, audioStreamCount, videoFps
        case audioBitRate, audioBits, audioSampleRate
    }
}

/// An episode or movie file as the server reports it.
public struct MediaFile: Decodable, Identifiable, Hashable, Sendable {
    public let id: Int
    public let size: Int64
    public let qualityName: String
    public let relativePath: String?
    public var path: String?
    public var seasonNumber: Int?
    public var dateAdded: Date?
    public var releaseGroup: String?
    public var sceneName: String?
    public var edition: String?
    public var languages: [String]
    public var customFormats: [String]
    public var customFormatScore: Int
    public var revision: FileRevision
    public var releaseType: FileReleaseType?
    public var mediaInfo: MediaInfo?
    /// Lidarr: the album the file belongs to.
    public var albumID: Int?
    /// The quality definition's id, used to preselect it when editing.
    public var qualityID: Int?
    /// The ids of `languages`, in the same order.
    public var languageIDs: [Int]

    public init(
        id: Int, size: Int64, qualityName: String, relativePath: String?,
        path: String? = nil, seasonNumber: Int? = nil, dateAdded: Date? = nil, releaseGroup: String? = nil,
        sceneName: String? = nil, edition: String? = nil, languages: [String] = [], customFormats: [String] = [],
        customFormatScore: Int = 0, revision: FileRevision = FileRevision(), releaseType: FileReleaseType? = nil,
        mediaInfo: MediaInfo? = nil, qualityID: Int? = nil, languageIDs: [Int] = []
    ) {
        self.id = id
        self.size = size
        self.qualityName = qualityName
        self.relativePath = relativePath
        self.path = path
        self.seasonNumber = seasonNumber
        self.dateAdded = dateAdded
        self.releaseGroup = releaseGroup
        self.sceneName = sceneName
        self.edition = edition
        self.languages = languages
        self.customFormats = customFormats
        self.customFormatScore = customFormatScore
        self.revision = revision
        self.releaseType = releaseType
        self.mediaInfo = mediaInfo
        self.qualityID = qualityID
        self.languageIDs = languageIDs
    }

    private struct Named: Decodable { let id: Int?; let name: String? }
    private struct Quality: Decodable { let quality: Named?; let revision: FileRevision? }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        size = try c.decodeIfPresent(Int64.self, forKey: .size) ?? 0
        qualityName = c.decodeQualityName(forKey: .quality)
        relativePath = try c.decodeIfPresent(String.self, forKey: .relativePath)
        path = try c.decodeIfPresent(String.self, forKey: .path)
        seasonNumber = try? c.decodeIfPresent(Int.self, forKey: .seasonNumber)
        dateAdded = try? c.decodeIfPresent(Date.self, forKey: .dateAdded)
        releaseGroup = (try? c.decodeIfPresent(String.self, forKey: .releaseGroup)).flatMap { $0.isEmpty ? nil : $0 }
        sceneName = (try? c.decodeIfPresent(String.self, forKey: .sceneName)).flatMap { $0.isEmpty ? nil : $0 }
        edition = (try? c.decodeIfPresent(String.self, forKey: .edition)).flatMap { $0.isEmpty ? nil : $0 }
        // Servers send `{"id": 0, "name": "Unknown"}` when they couldn't tell; that's no language.
        let knownLanguages = ((try? c.decodeArray(Named.self, forKey: .languages)) ?? [])
            .filter { $0.id != 0 && $0.name != "Unknown" }
        languages = knownLanguages.compactMap(\.name)
        languageIDs = knownLanguages.compactMap(\.id)
        customFormats = ((try? c.decodeArray(Named.self, forKey: .customFormats)) ?? []).compactMap(\.name)
        customFormatScore = (try? c.decodeIfPresent(Int.self, forKey: .customFormatScore)) ?? 0
        let quality = try? c.decodeIfPresent(Quality.self, forKey: .quality)
        revision = quality?.revision ?? FileRevision()
        qualityID = quality?.quality?.id
        releaseType = try? c.decodeIfPresent(FileReleaseType.self, forKey: .releaseType)
        mediaInfo = try? c.decodeIfPresent(MediaInfo.self, forKey: .mediaInfo)
        albumID = try? c.decodeIfPresent(Int.self, forKey: .albumId)
    }

    private enum CodingKeys: String, CodingKey {
        case id, size, quality, relativePath, path, seasonNumber, dateAdded, releaseGroup, sceneName, edition
        case languages, customFormats, customFormatScore, releaseType, mediaInfo, albumId
    }
}
