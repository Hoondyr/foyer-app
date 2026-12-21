import Core
import Foundation

/// A request's own state (Seerr's `MediaRequestStatus`).
public enum SeerrRequestStatus: Int, Sendable, Hashable, Decodable {
    case pending = 1, approved = 2, declined = 3, failed = 4, completed = 5
    case unknown = 0

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(Int.self)
        self = Self(rawValue: raw) ?? .unknown
    }
}

/// A title's state on the media server (Seerr's `MediaStatus`).
public enum SeerrMediaStatus: Int, Sendable, Hashable, Decodable {
    case unknown = 1, pending = 2, processing = 3, partiallyAvailable = 4, available = 5, blocklisted = 6, deleted = 7

    public init(from decoder: any Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(Int.self)) ?? 1
        self = Self(rawValue: raw) ?? .unknown
    }
}

public enum SeerrMediaType: String, LenientEnum, Hashable {
    case movie, tv, person, unknown
}

public struct SeerrUser: Decodable, Hashable, Sendable {
    public let id: Int
    public let displayName: String
    public let avatar: String?

    public init(id: Int, displayName: String, avatar: String? = nil) {
        self.id = id
        self.displayName = displayName
        self.avatar = avatar
    }

    enum CodingKeys: String, CodingKey { case id, displayName, username, email, avatar }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        // The first name that isn't blank: Seerr can send an empty displayName.
        let names = try [CodingKeys.displayName, .username, .email].map { try c.decodeIfPresent(String.self, forKey: $0) }
        displayName = names.compactMap(\.self).first { !$0.isEmpty } ?? "User \(id)"
        avatar = try c.decodeIfPresent(String.self, forKey: .avatar)
    }
}

public struct SeerrSeasonStatus: Decodable, Hashable, Sendable {
    public let seasonNumber: Int
    public let status: SeerrMediaStatus
    public let status4k: SeerrMediaStatus

    public init(seasonNumber: Int, status: SeerrMediaStatus, status4k: SeerrMediaStatus = .unknown) {
        self.seasonNumber = seasonNumber
        self.status = status
        self.status4k = status4k
    }

    enum CodingKeys: String, CodingKey { case seasonNumber, status, status4k }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        seasonNumber = try c.decode(Int.self, forKey: .seasonNumber)
        status = try c.decodeIfPresent(SeerrMediaStatus.self, forKey: .status) ?? .unknown
        status4k = try c.decodeIfPresent(SeerrMediaStatus.self, forKey: .status4k) ?? .unknown
    }
}

/// What Seerr knows of a title on the media server, and its requests (on details only).
public struct SeerrMediaInfo: Decodable, Hashable, Sendable {
    public let id: Int
    public let mediaType: SeerrMediaType
    public let tmdbId: Int
    public let tvdbId: Int?
    public let status: SeerrMediaStatus
    public let status4k: SeerrMediaStatus
    public let serviceId: Int?
    public let serviceId4k: Int?
    /// The Radarr or Sonarr item id.
    public let externalServiceId: Int?
    public let externalServiceId4k: Int?
    public let seasons: [SeerrSeasonStatus]
    public let requests: [SeerrRequest]

    public init(
        id: Int, mediaType: SeerrMediaType, tmdbId: Int, tvdbId: Int? = nil,
        status: SeerrMediaStatus, status4k: SeerrMediaStatus = .unknown,
        serviceId: Int? = nil, serviceId4k: Int? = nil, externalServiceId: Int? = nil, externalServiceId4k: Int? = nil,
        seasons: [SeerrSeasonStatus] = [], requests: [SeerrRequest] = []
    ) {
        self.id = id
        self.mediaType = mediaType
        self.tmdbId = tmdbId
        self.tvdbId = tvdbId
        self.status = status
        self.status4k = status4k
        self.serviceId = serviceId
        self.serviceId4k = serviceId4k
        self.externalServiceId = externalServiceId
        self.externalServiceId4k = externalServiceId4k
        self.seasons = seasons
        self.requests = requests
    }

    enum CodingKeys: String, CodingKey {
        case id, mediaType, tmdbId, tvdbId, status, status4k, serviceId, serviceId4k
        case externalServiceId, externalServiceId4k, seasons, requests
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(Int.self, forKey: .id) ?? 0
        mediaType = try c.decodeIfPresent(SeerrMediaType.self, forKey: .mediaType) ?? .unknown
        tmdbId = try c.decode(Int.self, forKey: .tmdbId)
        tvdbId = try c.decodeIfPresent(Int.self, forKey: .tvdbId)
        status = try c.decodeIfPresent(SeerrMediaStatus.self, forKey: .status) ?? .unknown
        status4k = try c.decodeIfPresent(SeerrMediaStatus.self, forKey: .status4k) ?? .unknown
        serviceId = try c.decodeIfPresent(Int.self, forKey: .serviceId)
        serviceId4k = try c.decodeIfPresent(Int.self, forKey: .serviceId4k)
        externalServiceId = try c.decodeIfPresent(Int.self, forKey: .externalServiceId)
        externalServiceId4k = try c.decodeIfPresent(Int.self, forKey: .externalServiceId4k)
        seasons = try c.seerrArray(SeerrSeasonStatus.self, forKey: .seasons)
        requests = try c.seerrArray(SeerrRequest.self, forKey: .requests)
    }
}

/// One request. `seasons` are the season numbers asked for (TV only).
public struct SeerrRequest: Decodable, Identifiable, Hashable, Sendable {
    public let id: Int
    public let status: SeerrRequestStatus
    public let type: SeerrMediaType
    public let is4k: Bool
    public let createdAt: Date?
    public let updatedAt: Date?
    public let requestedBy: SeerrUser?
    public let modifiedBy: SeerrUser?
    public let seasons: [Int]
    public let media: SeerrMediaInfo?

    public init(
        id: Int, status: SeerrRequestStatus, type: SeerrMediaType, is4k: Bool = false,
        createdAt: Date? = nil, updatedAt: Date? = nil, requestedBy: SeerrUser? = nil, modifiedBy: SeerrUser? = nil,
        seasons: [Int] = [], media: SeerrMediaInfo? = nil
    ) {
        self.id = id
        self.status = status
        self.type = type
        self.is4k = is4k
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.requestedBy = requestedBy
        self.modifiedBy = modifiedBy
        self.seasons = seasons
        self.media = media
    }

    enum CodingKeys: String, CodingKey { case id, status, type, is4k, createdAt, updatedAt, requestedBy, modifiedBy, seasons, media }
    struct Season: Decodable { let seasonNumber: Int }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        status = try c.decodeIfPresent(SeerrRequestStatus.self, forKey: .status) ?? .unknown
        media = try c.decodeIfPresent(SeerrMediaInfo.self, forKey: .media)
        type = try c.decodeIfPresent(SeerrMediaType.self, forKey: .type) ?? media?.mediaType ?? .unknown
        is4k = try c.decodeIfPresent(Bool.self, forKey: .is4k) ?? false
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt)
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt)
        requestedBy = try? c.decodeIfPresent(SeerrUser.self, forKey: .requestedBy)
        modifiedBy = try? c.decodeIfPresent(SeerrUser.self, forKey: .modifiedBy)
        seasons = try c.seerrArray(Season.self, forKey: .seasons).map(\.seasonNumber).sorted()
    }

    public var tmdbID: Int? { media?.tmdbId }
}

public struct SeerrPage<Item: Sendable>: Sendable {
    public let page: Int
    public let pages: Int
    public let total: Int
    public let results: [Item]

    public init(page: Int, pages: Int, total: Int, results: [Item]) {
        self.page = page
        self.pages = pages
        self.total = total
        self.results = results
    }

    public var hasMore: Bool { page < pages }
}

public struct SeerrRequestCount: Decodable, Equatable, Sendable {
    public let total: Int
    public let pending: Int
    public let approved: Int
    public let declined: Int
    public let processing: Int
    public let available: Int

    public init(total: Int = 0, pending: Int = 0, approved: Int = 0, declined: Int = 0, processing: Int = 0, available: Int = 0) {
        self.total = total
        self.pending = pending
        self.approved = approved
        self.declined = declined
        self.processing = processing
        self.available = available
    }

    enum CodingKeys: String, CodingKey { case total, pending, approved, declined, processing, available }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        total = try c.decodeIfPresent(Int.self, forKey: .total) ?? 0
        pending = try c.decodeIfPresent(Int.self, forKey: .pending) ?? 0
        approved = try c.decodeIfPresent(Int.self, forKey: .approved) ?? 0
        declined = try c.decodeIfPresent(Int.self, forKey: .declined) ?? 0
        processing = try c.decodeIfPresent(Int.self, forKey: .processing) ?? 0
        available = try c.decodeIfPresent(Int.self, forKey: .available) ?? 0
    }
}

public struct SeerrTitleID: Hashable, Sendable {
    public let type: SeerrMediaType
    public let tmdbId: Int

    public init(type: SeerrMediaType, tmdbId: Int) {
        self.type = type
        self.tmdbId = tmdbId
    }
}

public struct SeerrSeason: Decodable, Hashable, Sendable {
    public let seasonNumber: Int
    public let episodeCount: Int?
    public let name: String?

    public init(seasonNumber: Int, episodeCount: Int? = nil, name: String? = nil) {
        self.seasonNumber = seasonNumber
        self.episodeCount = episodeCount
        self.name = name
    }
}

/// A movie or show: a discover or search result, or its details.
public struct SeerrTitle: Decodable, Identifiable, Hashable, Sendable {
    public let id: SeerrTitleID
    public let name: String
    public let year: Int?
    public let posterPath: String?
    public let backdropPath: String?
    public let overview: String?
    public let genres: [String]
    public let runtime: Int?
    public let seasons: [SeerrSeason]
    public let tvdbId: Int?
    public let mediaInfo: SeerrMediaInfo?
    /// Everything else the details screens show; empty for discover and search results.
    public let details: SeerrTitleDetails

    public init(
        id: SeerrTitleID, name: String, year: Int? = nil, posterPath: String? = nil, backdropPath: String? = nil,
        overview: String? = nil, genres: [String] = [], runtime: Int? = nil, seasons: [SeerrSeason] = [],
        tvdbId: Int? = nil, mediaInfo: SeerrMediaInfo? = nil, details: SeerrTitleDetails = SeerrTitleDetails()
    ) {
        self.id = id
        self.name = name
        self.year = year
        self.posterPath = posterPath
        self.backdropPath = backdropPath
        self.overview = overview
        self.genres = genres
        self.runtime = runtime
        self.seasons = seasons
        self.tvdbId = tvdbId
        self.mediaInfo = mediaInfo
        self.details = details
    }

    enum CodingKeys: String, CodingKey {
        case id, mediaType, title, name, releaseDate, firstAirDate, posterPath, backdropPath, overview
        case genres, runtime, seasons, externalIds, mediaInfo, numberOfSeasons
    }
    struct Genre: Decodable { let name: String }
    struct ExternalIDs: Decodable { let tvdbId: Int? }

    /// `type` is used when the reply doesn't say (movie and TV details).
    init(from decoder: any Decoder, type fallback: SeerrMediaType) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let tmdb = try c.decode(Int.self, forKey: .id)
        let hasTitle = c.contains(.title)
        let type = try c.decodeIfPresent(SeerrMediaType.self, forKey: .mediaType)
            ?? (fallback != .unknown ? fallback : (hasTitle ? .movie : .tv))
        id = SeerrTitleID(type: type, tmdbId: tmdb)
        name = try c.decodeIfPresent(String.self, forKey: .title) ?? c.decodeIfPresent(String.self, forKey: .name) ?? ""
        let date = try c.decodeIfPresent(String.self, forKey: .releaseDate) ?? c.decodeIfPresent(String.self, forKey: .firstAirDate)
        year = date.flatMap { $0.count >= 4 ? Int($0.prefix(4)) : nil }
        posterPath = try c.decodeIfPresent(String.self, forKey: .posterPath)
        backdropPath = try c.decodeIfPresent(String.self, forKey: .backdropPath)
        overview = try c.decodeIfPresent(String.self, forKey: .overview)
        genres = try c.seerrArray(Genre.self, forKey: .genres).map(\.name)
        runtime = try c.decodeIfPresent(Int.self, forKey: .runtime)
        seasons = try c.seerrArray(SeerrSeason.self, forKey: .seasons)
        tvdbId = try c.decodeIfPresent(ExternalIDs.self, forKey: .externalIds)?.tvdbId
        mediaInfo = try c.decodeIfPresent(SeerrMediaInfo.self, forKey: .mediaInfo)
        details = (try? SeerrTitleDetails(from: decoder)) ?? SeerrTitleDetails()
    }

    public init(from decoder: any Decoder) throws {
        try self.init(from: decoder, type: .unknown)
    }
}

public struct SeerrCastMember: Decodable, Hashable, Sendable, Identifiable {
    public let id: Int
    public let name: String
    public let character: String?
    public let profilePath: String?

    public init(id: Int, name: String, character: String? = nil, profilePath: String? = nil) {
        self.id = id
        self.name = name
        self.character = character
        self.profilePath = profilePath
    }
}

/// The parts of movie and TV details only the title screen uses. Every field is optional;
/// anything missing is just not shown.
public struct SeerrTitleDetails: Decodable, Hashable, Sendable {
    public var tagline: String?
    /// TMDB's status: Released, In Production, Returning Series, Ended…
    public var status: String?
    /// "yyyy-MM-dd": the release date, or a show's first air date.
    public var releaseDate: String?
    public var lastAirDate: String?
    public var nextEpisode: NextEpisode?
    public var numberOfEpisodes: Int?
    public var voteAverage: Double?
    public var budget: Int?
    public var revenue: Int?
    public var originalLanguage: String?
    /// Directors for a movie, creators for a show.
    public var makers: [String] = []
    /// Studios for a movie, networks for a show.
    public var companies: [String] = []
    public var cast: [SeerrCastMember] = []
    /// The first YouTube trailer.
    public var trailer: URL?

    public struct NextEpisode: Decodable, Hashable, Sendable {
        public let airDate: String?
        public let seasonNumber: Int?
        public let episodeNumber: Int?
    }

    public init() {}

    /// A TMDB "yyyy-MM-dd" day as UTC midnight, so it shows as that day wherever the phone is.
    public static func day(_ text: String?) -> Date? {
        guard let text, text.count >= 10 else { return nil }
        let parts = text.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    enum CodingKeys: String, CodingKey {
        case tagline, status, releaseDate, firstAirDate, lastAirDate, nextEpisodeToAir, numberOfEpisodes
        case voteAverage, budget, revenue, originalLanguage, createdBy, credits, productionCompanies, networks, relatedVideos
    }
    struct Named: Decodable { let name: String? }
    struct CrewMember: Decodable { let name: String?; let job: String? }
    struct Credits: Decodable {
        let cast: [Lossy<SeerrCastMember>]?
        let crew: [Lossy<CrewMember>]?
    }
    struct Video: Decodable { let url: String?; let site: String?; let type: String? }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func nonEmpty(_ text: String?) -> String? { text?.isEmpty == false ? text : nil }
        tagline = nonEmpty(try? c.decodeIfPresent(String.self, forKey: .tagline))
        status = nonEmpty(try? c.decodeIfPresent(String.self, forKey: .status))
        releaseDate = nonEmpty((try? c.decodeIfPresent(String.self, forKey: .releaseDate)) ?? (try? c.decodeIfPresent(String.self, forKey: .firstAirDate)))
        lastAirDate = nonEmpty(try? c.decodeIfPresent(String.self, forKey: .lastAirDate))
        nextEpisode = try? c.decodeIfPresent(NextEpisode.self, forKey: .nextEpisodeToAir)
        numberOfEpisodes = try? c.decodeIfPresent(Int.self, forKey: .numberOfEpisodes)
        voteAverage = (try? c.decodeIfPresent(Double.self, forKey: .voteAverage)).flatMap { $0 > 0 ? $0 : nil }
        budget = (try? c.decodeIfPresent(Int.self, forKey: .budget)).flatMap { $0 > 0 ? $0 : nil }
        revenue = (try? c.decodeIfPresent(Int.self, forKey: .revenue)).flatMap { $0 > 0 ? $0 : nil }
        originalLanguage = nonEmpty(try? c.decodeIfPresent(String.self, forKey: .originalLanguage))
        let credits = try? c.decodeIfPresent(Credits.self, forKey: .credits)
        cast = Array((credits?.cast ?? []).compactMap(\.value).prefix(20))
        let creators = ((try? c.decodeIfPresent([Named].self, forKey: .createdBy)) ?? []).compactMap(\.name)
        let directors = (credits?.crew ?? []).compactMap(\.value).filter { $0.job == "Director" }.compactMap(\.name)
        makers = creators.isEmpty ? directors : creators
        let networks = ((try? c.decodeIfPresent([Named].self, forKey: .networks)) ?? []).compactMap(\.name)
        let studios = ((try? c.decodeIfPresent([Named].self, forKey: .productionCompanies)) ?? []).compactMap(\.name)
        companies = Array((networks.isEmpty ? studios : networks).prefix(3))
        let videos = (try? c.decodeIfPresent([Lossy<Video>].self, forKey: .relatedVideos)) ?? []
        trailer = videos.compactMap(\.value)
            .first { $0.site == "YouTube" && $0.type == "Trailer" }
            .flatMap { $0.url.flatMap(URL.init(string:)) }
    }
}

/// Rotten Tomatoes and IMDb scores for a movie (Seerr's `ratingscombined`).
public struct SeerrRatings: Decodable, Equatable, Sendable {
    public let criticsScore: Int?
    public let criticsRating: String?
    public let audienceScore: Int?
    public let imdbScore: Double?

    public init(criticsScore: Int? = nil, criticsRating: String? = nil, audienceScore: Int? = nil, imdbScore: Double? = nil) {
        self.criticsScore = criticsScore
        self.criticsRating = criticsRating
        self.audienceScore = audienceScore
        self.imdbScore = imdbScore
    }

    enum CodingKeys: String, CodingKey { case rt, imdb }
    struct RT: Decodable { let criticsScore: Int?; let criticsRating: String?; let audienceScore: Int? }
    struct IMDb: Decodable { let criticsScore: Double? }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rt = try? c.decodeIfPresent(RT.self, forKey: .rt)
        let imdb = try? c.decodeIfPresent(IMDb.self, forKey: .imdb)
        criticsScore = rt?.criticsScore
        criticsRating = rt?.criticsRating
        audienceScore = rt?.audienceScore
        imdbScore = imdb?.criticsScore
    }

    public var isEmpty: Bool { criticsScore == nil && audienceScore == nil && imdbScore == nil }
}

/// The request list's status filter, in menu order. Seerr has no "declined" filter.
public enum SeerrRequestFilter: String, CaseIterable, Sendable {
    case pending, approved, processing, available, failed, all

    public var title: String {
        switch self {
        case .pending: "Pending"
        case .approved: "Approved"
        case .processing: "Processing"
        case .available: "Available"
        case .failed: "Failed"
        case .all: "All"
        }
    }
}

public enum SeerrRequestSort: String, CaseIterable, Sendable {
    case added, modified

    public var title: String { self == .added ? "Added" : "Modified" }
}

/// One of Seerr's Radarr or Sonarr servers, with its defaults.
public struct SeerrArrServer: Decodable, Identifiable, Hashable, Sendable {
    public let id: Int
    public let name: String
    public let is4k: Bool
    public let isDefault: Bool
    public let activeProfileId: Int?
    public let activeDirectory: String?
    public let activeLanguageProfileId: Int?

    public init(
        id: Int, name: String, is4k: Bool = false, isDefault: Bool = false,
        activeProfileId: Int? = nil, activeDirectory: String? = nil, activeLanguageProfileId: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.is4k = is4k
        self.isDefault = isDefault
        self.activeProfileId = activeProfileId
        self.activeDirectory = activeDirectory
        self.activeLanguageProfileId = activeLanguageProfileId
    }

    enum CodingKeys: String, CodingKey { case id, name, is4k, isDefault, activeProfileId, activeDirectory, activeLanguageProfileId }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Server \(id)"
        is4k = try c.decodeIfPresent(Bool.self, forKey: .is4k) ?? false
        isDefault = try c.decodeIfPresent(Bool.self, forKey: .isDefault) ?? false
        activeProfileId = try c.decodeIfPresent(Int.self, forKey: .activeProfileId)
        activeDirectory = try c.decodeIfPresent(String.self, forKey: .activeDirectory)
        activeLanguageProfileId = try c.decodeIfPresent(Int.self, forKey: .activeLanguageProfileId)
    }
}

public struct SeerrProfile: Decodable, Identifiable, Hashable, Sendable {
    public let id: Int
    public let name: String

    public init(id: Int, name: String) {
        self.id = id
        self.name = name
    }
}

/// What a Seerr arr server offers in the request sheet.
public struct SeerrArrOptions: Decodable, Hashable, Sendable {
    public let profiles: [SeerrProfile]
    public let rootFolders: [String]
    public let languageProfiles: [SeerrProfile]

    public init(profiles: [SeerrProfile] = [], rootFolders: [String] = [], languageProfiles: [SeerrProfile] = []) {
        self.profiles = profiles
        self.rootFolders = rootFolders
        self.languageProfiles = languageProfiles
    }

    enum CodingKeys: String, CodingKey { case profiles, rootFolders, languageProfiles }
    struct Folder: Decodable { let path: String }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        profiles = try c.seerrArray(SeerrProfile.self, forKey: .profiles)
        rootFolders = try c.seerrArray(Folder.self, forKey: .rootFolders).map(\.path)
        languageProfiles = (try? c.seerrArray(SeerrProfile.self, forKey: .languageProfiles)) ?? []
    }
}

/// Where Seerr reaches one of its arr servers (admin settings), to find the same server in Foyer.
public struct SeerrArrAddress: Decodable, Hashable, Sendable {
    public let id: Int
    public let hostname: String
    public let port: Int
    public let useSsl: Bool
    public let baseUrl: String
    public let is4k: Bool

    public init(id: Int, hostname: String, port: Int, useSsl: Bool = false, baseUrl: String = "", is4k: Bool = false) {
        self.id = id
        self.hostname = hostname
        self.port = port
        self.useSsl = useSsl
        self.baseUrl = baseUrl
        self.is4k = is4k
    }

    enum CodingKeys: String, CodingKey { case id, hostname, port, useSsl, baseUrl, is4k }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        hostname = try c.decodeIfPresent(String.self, forKey: .hostname) ?? ""
        port = try c.decodeIfPresent(Int.self, forKey: .port) ?? 0
        useSsl = try c.decodeIfPresent(Bool.self, forKey: .useSsl) ?? false
        baseUrl = try c.decodeIfPresent(String.self, forKey: .baseUrl) ?? ""
        is4k = try c.decodeIfPresent(Bool.self, forKey: .is4k) ?? false
    }
}

/// A new request as Foyer sends it. Overrides left nil use Seerr's defaults.
public struct SeerrNewRequest: Equatable, Sendable {
    public var type: SeerrMediaType
    public var tmdbId: Int
    public var tvdbId: Int?
    public var seasons: [Int]
    public var is4k: Bool
    public var serverId: Int?
    public var profileId: Int?
    public var rootFolder: String?
    public var languageProfileId: Int?

    public init(
        type: SeerrMediaType, tmdbId: Int, tvdbId: Int? = nil, seasons: [Int] = [], is4k: Bool = false,
        serverId: Int? = nil, profileId: Int? = nil, rootFolder: String? = nil, languageProfileId: Int? = nil
    ) {
        self.type = type
        self.tmdbId = tmdbId
        self.tvdbId = tvdbId
        self.seasons = seasons
        self.is4k = is4k
        self.serverId = serverId
        self.profileId = profileId
        self.rootFolder = rootFolder
        self.languageProfileId = languageProfileId
    }

    /// The JSON body: only keys that carry a value.
    public var body: JSONValue {
        var object: [String: JSONValue] = [
            "mediaType": .string(type.rawValue),
            "mediaId": .number(Double(tmdbId)),
            "is4k": .bool(is4k),
        ]
        if type == .tv {
            object["seasons"] = .array(seasons.map { .number(Double($0)) })
            if let tvdbId { object["tvdbId"] = .number(Double(tvdbId)) }
        }
        if let serverId { object["serverId"] = .number(Double(serverId)) }
        if let profileId { object["profileId"] = .number(Double(profileId)) }
        if let rootFolder { object["rootFolder"] = .string(rootFolder) }
        if let languageProfileId { object["languageProfileId"] = .number(Double(languageProfileId)) }
        return .object(object)
    }
}

/// Seerr's `GET status`.
public struct SeerrServerStatus: Decodable, Equatable, Sendable {
    public let version: String
    public let updateAvailable: Bool

    public init(version: String, updateAvailable: Bool = false) {
        self.version = version
        self.updateAvailable = updateAvailable
    }

    enum CodingKeys: String, CodingKey { case version, updateAvailable }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(String.self, forKey: .version) ?? ""
        updateAvailable = try c.decodeIfPresent(Bool.self, forKey: .updateAvailable) ?? false
    }
}

extension KeyedDecodingContainer {
    /// A missing or null array decodes as empty.
    func seerrArray<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> [T] {
        try decodeIfPresent([T].self, forKey: key) ?? []
    }
}
