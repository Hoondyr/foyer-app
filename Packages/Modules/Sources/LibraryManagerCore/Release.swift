import Core
import Foundation

public enum ReleaseProtocol: String, LenientEnum, Hashable, CaseIterable {
    case torrent, usenet, unknown

    public var title: String {
        switch self {
        case .torrent: "Torrent"
        case .usenet: "Usenet"
        case .unknown: "Unknown"
        }
    }
}

/// One result of an interactive (manual) search, as Sonarr and Radarr report it.
public struct Release: Decodable, Identifiable, Hashable, Sendable {
    /// The server caches results by indexer and guid; the same guid can come from two indexers.
    public var id: String { "\(indexerId)_\(guid)" }
    public let guid: String
    public let indexerId: Int
    public let indexer: String
    public let title: String
    public let qualityName: String
    public let qualityWeight: Int
    public let customFormatScore: Int
    public let customFormats: [String]
    public let size: Int64
    public let languages: [String]
    public let seeders: Int?
    public let leechers: Int?
    public let `protocol`: ReleaseProtocol
    public let publishDate: Date?
    public let ageHours: Double
    public let approved: Bool
    public let rejected: Bool
    public let rejections: [String]
    public let infoUrl: URL?
    public let fullSeason: Bool
    /// How many episodes the release covers (1 for movies), for the bitrate estimate.
    public let episodeCount: Int

    public init(
        guid: String, indexerId: Int, indexer: String, title: String, qualityName: String, qualityWeight: Int = 0,
        customFormatScore: Int = 0, customFormats: [String] = [], size: Int64, languages: [String] = [],
        seeders: Int? = nil, leechers: Int? = nil, protocol: ReleaseProtocol, publishDate: Date? = nil,
        ageHours: Double = 0, approved: Bool, rejected: Bool, rejections: [String] = [], infoUrl: URL? = nil,
        fullSeason: Bool = false, episodeCount: Int = 1
    ) {
        self.guid = guid
        self.indexerId = indexerId
        self.indexer = indexer
        self.title = title
        self.qualityName = qualityName
        self.qualityWeight = qualityWeight
        self.customFormatScore = customFormatScore
        self.customFormats = customFormats
        self.size = size
        self.languages = languages
        self.seeders = seeders
        self.leechers = leechers
        self.protocol = `protocol`
        self.publishDate = publishDate
        self.ageHours = ageHours
        self.approved = approved
        self.rejected = rejected
        self.rejections = rejections
        self.infoUrl = infoUrl
        self.fullSeason = fullSeason
        self.episodeCount = episodeCount
    }

    private struct Named: Decodable { let name: String? }

    private enum CodingKeys: String, CodingKey {
        case guid, indexerId, indexer, title, quality, qualityWeight, customFormatScore, customFormats, size, languages
        case seeders, leechers, `protocol`, publishDate, ageHours, approved, rejected, rejections, infoUrl, fullSeason
        case episodeNumbers, mappedEpisodeInfo, mappedEpisodeNumbers
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guid = try c.decode(String.self, forKey: .guid)
        indexerId = try c.decodeIfPresent(Int.self, forKey: .indexerId) ?? 0
        indexer = try c.decodeIfPresent(String.self, forKey: .indexer) ?? "Unknown"
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? guid
        qualityName = c.decodeQualityName(forKey: .quality)
        qualityWeight = try c.decodeIfPresent(Int.self, forKey: .qualityWeight) ?? 0
        customFormatScore = try c.decodeIfPresent(Int.self, forKey: .customFormatScore) ?? 0
        customFormats = try c.decodeArray(Named.self, forKey: .customFormats).compactMap(\.name)
        size = try c.decodeIfPresent(Int64.self, forKey: .size) ?? 0
        languages = try c.decodeArray(Named.self, forKey: .languages).compactMap(\.name)
        seeders = try c.decodeIfPresent(Int.self, forKey: .seeders)
        leechers = try c.decodeIfPresent(Int.self, forKey: .leechers)
        self.protocol = try c.decodeIfPresent(ReleaseProtocol.self, forKey: .protocol) ?? .unknown
        publishDate = try? c.decodeIfPresent(Date.self, forKey: .publishDate)
        ageHours = try c.decodeIfPresent(Double.self, forKey: .ageHours) ?? 0
        approved = try c.decodeIfPresent(Bool.self, forKey: .approved) ?? false
        rejected = try c.decodeIfPresent(Bool.self, forKey: .rejected) ?? false
        rejections = try c.decodeArray(RejectionText.self, forKey: .rejections).compactMap(\.text)
        infoUrl = (try? c.decodeIfPresent(String.self, forKey: .infoUrl)).flatMap { $0.flatMap(URL.init(string:)) }
        fullSeason = try c.decodeIfPresent(Bool.self, forKey: .fullSeason) ?? false
        let mapped = (try? c.decodeIfPresent([JSONValue].self, forKey: .mappedEpisodeInfo))??.count ?? 0
        let numbers = (try? c.decodeIfPresent([Int].self, forKey: .episodeNumbers))??.count ?? 0
        let mappedNumbers = (try? c.decodeIfPresent([Int].self, forKey: .mappedEpisodeNumbers))??.count ?? 0
        episodeCount = max(mapped, numbers, mappedNumbers, 1)
    }
}

public enum CommandState: String, LenientEnum, Hashable {
    case queued, started, completed, failed, aborted, cancelled, unknown
}

/// The state of a server command such as a search.
public struct CommandStatus: Decodable, Hashable, Sendable {
    public let id: Int
    public let state: CommandState
    public let message: String?

    public init(id: Int, state: CommandState, message: String?) {
        self.id = id
        self.state = state
        self.message = message
    }

    private enum CodingKeys: String, CodingKey { case id, status, message }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        state = try c.decodeIfPresent(CommandState.self, forKey: .status) ?? .unknown
        message = try c.decodeIfPresent(String.self, forKey: .message)
    }
}

/// One search a release screen can run: the season, episode or movie it was opened for.
public protocol ReleaseSearching: Sendable {
    var title: String { get }
    var runtimeMinutes: Int? { get }
    /// Episodes in the season, for season packs that don't list their episodes.
    var seasonEpisodeCount: Int? { get }
    var showsLanguages: Bool { get }
    var bitrateInKbps: Bool { get }
    func search() async throws(APIError) -> [Release]
    func grab(_ release: Release) async throws(APIError)
}

extension ReleaseSearching {
    public var seasonEpisodeCount: Int? { nil }
    /// Lidarr releases carry no languages, so music hides the row.
    public var showsLanguages: Bool { true }
    /// Music bitrates read better in kbps (320, 1411) than Mbps.
    public var bitrateInKbps: Bool { false }
}

/// Which grabs are running or done, so a release can't be sent twice.
public struct GrabTracker: Sendable {
    public enum State: Equatable, Sendable { case idle, inFlight, sent }

    private var states: [String: State] = [:]

    public init() {}

    public func state(_ id: String) -> State { states[id] ?? .idle }

    /// Returns false when this release is already being grabbed or was sent.
    public mutating func begin(_ id: String) -> Bool {
        guard state(id) == .idle else { return false }
        states[id] = .inFlight
        return true
    }

    public mutating func finish(_ id: String, succeeded: Bool) {
        states[id] = succeeded ? .sent : nil
    }
}

/// A rejection reason. Sonarr v4 sends strings; newer versions send `{"reason": …}` objects.
struct RejectionText: Decodable {
    let text: String?

    init(from decoder: any Decoder) throws {
        if let string = try? decoder.singleValueContainer().decode(String.self) {
            text = string
        } else {
            let c = try decoder.container(keyedBy: Keys.self)
            text = try c.decodeIfPresent(String.self, forKey: .reason) ?? c.decodeIfPresent(String.self, forKey: .message)
        }
    }

    private enum Keys: String, CodingKey { case reason, message }
}
