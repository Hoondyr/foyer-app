import Core
import Foundation

/// The Sonarr or Radarr item a Bazarr call is about, by the ids those servers use.
public enum BazarrItem: Hashable, Sendable {
    case movie(radarrID: Int)
    case episode(seriesID: Int, episodeID: Int)
}

/// A subtitle Bazarr knows about. `path == nil` means it is embedded in the video file.
public struct BazarrSubtitle: Decodable, Hashable, Sendable, Identifiable {
    public let name: String
    public let code2: String
    public let forced: Bool
    public let hi: Bool
    public let path: String?

    public init(name: String, code2: String, forced: Bool = false, hi: Bool = false, path: String?) {
        self.name = name
        self.code2 = code2
        self.forced = forced
        self.hi = hi
        self.path = path
    }

    public var isEmbedded: Bool { path == nil }
    public var id: String { "\(code2)-\(forced)-\(hi)-\(path ?? "embedded")" }
    public var language: BazarrLanguage { BazarrLanguage(name: name, code2: code2, forced: forced, hi: hi) }
    public var tag: String { language.tag }

    enum CodingKeys: String, CodingKey { case name, code2, forced, hi, path }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        code2 = try c.decodeIfPresent(String.self, forKey: .code2) ?? ""
        forced = try c.decodeIfPresent(Bool.self, forKey: .forced) ?? false
        hi = try c.decodeIfPresent(Bool.self, forKey: .hi) ?? false
        path = try c.decodeIfPresent(String.self, forKey: .path)
    }
}

/// A language (with its forced and hearing-impaired flags), as Bazarr lists wanted ones.
public struct BazarrLanguage: Decodable, Hashable, Sendable, Identifiable {
    public let name: String
    public let code2: String
    public let forced: Bool
    public let hi: Bool

    public init(name: String, code2: String, forced: Bool = false, hi: Bool = false) {
        self.name = name
        self.code2 = code2
        self.forced = forced
        self.hi = hi
    }

    public var id: String { "\(code2)-\(forced)-\(hi)" }

    /// "EN", "EN HI", "FR F".
    public var tag: String {
        var text = code2.uppercased()
        if forced { text += " F" }
        if hi { text += " HI" }
        return text
    }

    enum CodingKeys: String, CodingKey { case name, code2, forced, hi }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        code2 = try c.decodeIfPresent(String.self, forKey: .code2) ?? ""
        forced = try c.decodeIfPresent(Bool.self, forKey: .forced) ?? false
        hi = try c.decodeIfPresent(Bool.self, forKey: .hi) ?? false
    }
}

/// What Bazarr has and still wants for one movie or episode.
public struct BazarrSubtitleState: Hashable, Sendable {
    public var subtitles: [BazarrSubtitle]
    public var missing: [BazarrLanguage]
    public var profileID: Int?

    public init(subtitles: [BazarrSubtitle], missing: [BazarrLanguage], profileID: Int?) {
        self.subtitles = subtitles
        self.missing = missing
        self.profileID = profileID
    }
}

public struct BazarrEpisodeState: Hashable, Sendable, Identifiable {
    /// Sonarr's episode id.
    public let id: Int
    public let season: Int
    public let episode: Int
    public let title: String?
    public var state: BazarrSubtitleState

    public init(id: Int, season: Int, episode: Int, title: String?, state: BazarrSubtitleState) {
        self.id = id
        self.season = season
        self.episode = episode
        self.title = title
        self.state = state
    }
}

public struct BazarrProfile: Decodable, Hashable, Sendable, Identifiable {
    public let id: Int
    public let name: String

    public init(id: Int, name: String) {
        self.id = id
        self.name = name
    }

    enum CodingKeys: String, CodingKey { case id = "profileId", name }
}

/// One subtitle offered by a provider in a manual search.
public struct BazarrProviderResult: Decodable, Hashable, Sendable, Identifiable {
    public let provider: String
    public let subtitle: String
    public let language: String
    public let forced: Bool
    public let hi: Bool
    public let originalFormat: Bool
    public let score: Int
    public let releaseInfo: [String]
    public let uploader: String?

    public var id: String { "\(provider)-\(subtitle)" }

    public init(provider: String, subtitle: String, language: String, forced: Bool = false, hi: Bool = false,
                originalFormat: Bool = false, score: Int = 0, releaseInfo: [String] = [], uploader: String? = nil) {
        self.provider = provider
        self.subtitle = subtitle
        self.language = language
        self.forced = forced
        self.hi = hi
        self.originalFormat = originalFormat
        self.score = score
        self.releaseInfo = releaseInfo
        self.uploader = uploader
    }

    enum CodingKeys: String, CodingKey {
        case provider, subtitle, language, forced, score, uploader
        case hi = "hearing_impaired", originalFormat = "original_format", releaseInfo = "release_info"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        provider = try c.decodeIfPresent(String.self, forKey: .provider) ?? ""
        subtitle = try c.decodeIfPresent(String.self, forKey: .subtitle) ?? ""
        language = try c.decodeIfPresent(String.self, forKey: .language) ?? ""
        forced = c.decodeFlag(forKey: .forced)
        hi = c.decodeFlag(forKey: .hi)
        originalFormat = c.decodeFlag(forKey: .originalFormat)
        score = (try? c.decodeIfPresent(Int.self, forKey: .score)) ?? 0
        releaseInfo = try c.decodeArray(String.self, forKey: .releaseInfo)
        uploader = try? c.decodeIfPresent(String.self, forKey: .uploader)
    }
}

public struct BazarrWantedEpisode: Hashable, Sendable, Identifiable {
    public let seriesID: Int
    public let episodeID: Int
    public let seriesTitle: String
    /// Bazarr's "1x01".
    public let episodeCode: String
    public let episodeTitle: String?
    public let missing: [BazarrLanguage]
    public var id: Int { episodeID }

    public init(seriesID: Int, episodeID: Int, seriesTitle: String, episodeCode: String, episodeTitle: String?, missing: [BazarrLanguage]) {
        self.seriesID = seriesID
        self.episodeID = episodeID
        self.seriesTitle = seriesTitle
        self.episodeCode = episodeCode
        self.episodeTitle = episodeTitle
        self.missing = missing
    }
}

public struct BazarrWantedMovie: Hashable, Sendable, Identifiable {
    public let radarrID: Int
    public let title: String
    public let missing: [BazarrLanguage]
    public var id: Int { radarrID }

    public init(radarrID: Int, title: String, missing: [BazarrLanguage]) {
        self.radarrID = radarrID
        self.title = title
        self.missing = missing
    }
}

public struct BazarrPage<Item: Sendable>: Sendable {
    public let items: [Item]
    public let total: Int

    public init(items: [Item], total: Int) {
        self.items = items
        self.total = total
    }
}

extension KeyedDecodingContainer {
    /// Decodes `[T]`, treating a missing key or `null` as empty.
    func decodeArray<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> [T] {
        try decodeIfPresent([T].self, forKey: key) ?? []
    }

    /// Bazarr sends some flags as `true` and some as the strings "True" / "False".
    func decodeFlag(forKey key: Key) -> Bool {
        if let value = try? decodeIfPresent(Bool.self, forKey: key) { return value }
        if let text = try? decodeIfPresent(String.self, forKey: key) { return text.lowercased() == "true" }
        return false
    }
}
