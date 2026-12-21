import Core
import Foundation

/// Which kind of library a manual import matches files against.
public enum ImportKind: Sendable {
    /// Lidarr's `artist` matches a file to an artist, then an album (by id) and its tracks.
    case series, movie, artist

    /// The id key the server uses for the matched item.
    public var mediaKey: String {
        switch self {
        case .series: "seriesId"
        case .movie: "movieId"
        case .artist: "artistId"
        }
    }

    /// The command that imports a folder on its own ("Import Automatically").
    public var scanCommand: String {
        switch self {
        case .series: "DownloadedEpisodesScan"
        case .movie: "DownloadedMoviesScan"
        case .artist: "DownloadedAlbumsScan"
        }
    }

    /// What the media picker calls the item.
    public var mediaNoun: String {
        switch self {
        case .series: "Series"
        case .movie: "Movie"
        case .artist: "Artist"
        }
    }
}

/// How the server puts files into the library: the same two choices as Radarr's and Sonarr's own
/// Manual Import. There is no "Auto"; Hardlink/Copy is the default.
public enum ImportMode: String, CaseIterable, Sendable {
    case move, copy

    public var title: String {
        switch self {
        case .move: "Move Files"
        case .copy: "Hardlink/Copy Files"
        }
    }

    /// The one-line name in Manual Import's subtitle.
    public var shortTitle: String {
        switch self {
        case .move: "Move"
        case .copy: "Hardlink/Copy"
        }
    }
}

public struct ImportEpisode: Decodable, Identifiable, Hashable, Sendable {
    public let id: Int
    public let seasonNumber: Int
    public let episodeNumber: Int
    public let title: String?
    public let hasFile: Bool

    public init(id: Int, seasonNumber: Int, episodeNumber: Int, title: String?, hasFile: Bool) {
        self.id = id
        self.seasonNumber = seasonNumber
        self.episodeNumber = episodeNumber
        self.title = title
        self.hasFile = hasFile
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        seasonNumber = try c.decodeIfPresent(Int.self, forKey: .seasonNumber) ?? 0
        episodeNumber = try c.decodeIfPresent(Int.self, forKey: .episodeNumber) ?? 0
        title = try c.decodeIfPresent(String.self, forKey: .title)
        hasFile = try c.decodeIfPresent(Bool.self, forKey: .hasFile) ?? false
    }

    private enum CodingKeys: String, CodingKey { case id, seasonNumber, episodeNumber, title, hasFile }
}

/// One quality from the server's quality definitions. `raw` is the definition's `quality` object.
public struct QualityOption: Decodable, Identifiable, Hashable, Sendable {
    public let id: Int
    public let name: String
    public let raw: JSONValue

    public init(id: Int, name: String, raw: JSONValue) {
        self.id = id
        self.name = name
        self.raw = raw
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        raw = try c.decode(JSONValue.self, forKey: .quality)
        guard case let .number(id)? = raw["id"], case let .string(name)? = raw["name"] else {
            throw DecodingError.dataCorruptedError(forKey: .quality, in: c, debugDescription: "Quality without id or name")
        }
        self.id = Int(id)
        self.name = name
    }

    /// The quality model a file carries when the user picks this quality.
    public var modelJSON: JSONValue {
        .object([
            "quality": raw,
            "revision": .object(["version": .number(1), "real": .number(0), "isRepack": .bool(false)]),
        ])
    }

    private enum CodingKeys: String, CodingKey { case quality }
}

public struct LanguageOption: Decodable, Identifiable, Hashable, Sendable {
    public let id: Int
    public let name: String

    public init(id: Int, name: String) {
        self.id = id
        self.name = name
    }

    /// The languages a file can have: Radarr's "Any" (-1) and "Original" (-2) are profile
    /// settings, not languages, so they're left out.
    public static func forFiles(_ all: [LanguageOption]) -> [LanguageOption] {
        all.filter { $0.id >= 0 }
    }

    /// "Unknown" (id 0) means no language, so it can't sit next to a real one: ticking a
    /// language drops Unknown, and ticking Unknown drops the rest.
    public static let unknownID = 0

    public static func toggling(_ id: Int, in selection: Set<Int>) -> Set<Int> {
        if selection.contains(id) { return selection.subtracting([id]) }
        if id == unknownID { return [id] }
        return selection.subtracting([unknownID]).union([id])
    }
}

/// A file the server found for a download, with its current match. Quality and languages stay
/// as the server's JSON so they go back unchanged unless the user picks new ones.
public struct ManualImportFile: Decodable, Identifiable, Hashable, Sendable {
    public var id: String { path }
    public let path: String
    public let relativePath: String
    public let folderName: String?
    public let size: Int64
    public let downloadID: String?
    public var mediaID: Int?
    public var mediaTitle: String?
    public var mediaYear: Int?
    public var seasonNumber: Int?
    public var episodes: [ImportEpisode]
    public var quality: JSONValue?
    public var languages: JSONValue
    public var releaseGroup: String?
    public let indexerFlags: Int
    public let releaseType: JSONValue?
    public var rejections: [String]
    /// Lidarr: the album (by id), the edition the server picked, and whether it may switch editions.
    public var albumID: Int?
    public var albumTitle: String?
    public var albumReleaseID: Int?
    public let disableReleaseSwitching: Bool

    private struct Media: Decodable {
        let id: Int?
        let title: String?
        let year: Int?
        let artistName: String?
    }

    /// A Lidarr track in the shape of an episode: disc for season, position on the album for number.
    private struct TrackFields: Decodable {
        let id: Int
        let mediumNumber: Int?
        let absoluteTrackNumber: Int?
        let title: String?
        let hasFile: Bool?
    }

    private enum CodingKeys: String, CodingKey {
        case path, relativePath, folderName, size, downloadId, series, seriesId, movie, movieId, seasonNumber, episodes
        case quality, languages, releaseGroup, indexerFlags, releaseType, rejections
        case artist, artistId, album, albumReleaseId, tracks, disableReleaseSwitching
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        path = try c.decode(String.self, forKey: .path)
        relativePath = try c.decodeIfPresent(String.self, forKey: .relativePath)
            ?? path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? path
        folderName = try c.decodeIfPresent(String.self, forKey: .folderName)
        size = try c.decodeIfPresent(Int64.self, forKey: .size) ?? 0
        downloadID = try c.decodeIfPresent(String.self, forKey: .downloadId)
        let media = try c.decodeIfPresent(Media.self, forKey: .series) ?? c.decodeIfPresent(Media.self, forKey: .movie)
            ?? c.decodeIfPresent(Media.self, forKey: .artist)
        let looseID = try c.decodeIfPresent(Int.self, forKey: .seriesId) ?? c.decodeIfPresent(Int.self, forKey: .movieId)
            ?? c.decodeIfPresent(Int.self, forKey: .artistId)
        mediaID = media?.id.flatMap { $0 > 0 ? $0 : nil } ?? looseID.flatMap { $0 > 0 ? $0 : nil }
        mediaTitle = media?.title ?? media?.artistName
        mediaYear = media?.year
        seasonNumber = try c.decodeIfPresent(Int.self, forKey: .seasonNumber)
        let album = try c.decodeIfPresent(Media.self, forKey: .album)
        albumID = album?.id.flatMap { $0 > 0 ? $0 : nil }
        albumTitle = album?.title
        albumReleaseID = try c.decodeIfPresent(Int.self, forKey: .albumReleaseId).flatMap { $0 > 0 ? $0 : nil }
        disableReleaseSwitching = try c.decodeIfPresent(Bool.self, forKey: .disableReleaseSwitching) ?? false
        if c.contains(.tracks) {
            episodes = try c.decodeArray(TrackFields.self, forKey: .tracks).map {
                ImportEpisode(id: $0.id, seasonNumber: $0.mediumNumber ?? 1, episodeNumber: $0.absoluteTrackNumber ?? 0,
                              title: $0.title, hasFile: $0.hasFile ?? false)
            }
        } else {
            episodes = try c.decodeArray(ImportEpisode.self, forKey: .episodes)
        }
        quality = try c.decodeIfPresent(JSONValue.self, forKey: .quality).flatMap { $0 == .null ? nil : $0 }
        languages = try c.decodeIfPresent(JSONValue.self, forKey: .languages).flatMap { $0 == .null ? nil : $0 } ?? .array([])
        releaseGroup = try c.decodeIfPresent(String.self, forKey: .releaseGroup).flatMap { $0.isEmpty ? nil : $0 }
        indexerFlags = try c.decodeIfPresent(Int.self, forKey: .indexerFlags) ?? 0
        releaseType = try c.decodeIfPresent(JSONValue.self, forKey: .releaseType)
        rejections = try c.decodeArray(RejectionText.self, forKey: .rejections).compactMap(\.text)
    }

    public var qualityName: String {
        if case let .string(name)? = quality?["quality"]?["name"] { return name }
        return "Unknown"
    }

    public var qualityID: Int? {
        if case let .number(id)? = quality?["quality"]?["id"] { return Int(id) }
        return nil
    }

    public var languageIDs: Set<Int> {
        guard case let .array(items) = languages else { return [] }
        return Set(items.compactMap { (item: JSONValue) -> Int? in if case let .number(id)? = item["id"] { Int(id) } else { nil } })
    }

    public var languageNames: [String] {
        guard case let .array(items) = languages else { return [] }
        return items.compactMap { (item: JSONValue) -> String? in if case let .string(name)? = item["name"] { name } else { nil } }
    }

    /// "Show · S1 · E5–E6" for series, "Movie (2001)" for movies, "Artist · Album · Tracks 1–3" for music.
    public func matchLine(_ kind: ImportKind) -> String {
        switch kind {
        case .artist:
            guard mediaID != nil else { return "No artist chosen" }
            let artist = mediaTitle ?? "Artist"
            guard albumID != nil else { return "\(artist) · No album" }
            let album = albumTitle ?? "Album"
            let numbers = episodes.map(\.episodeNumber).sorted()
            guard !numbers.isEmpty else { return "\(artist) · \(album) · No tracks" }
            let tracks = Self.ranges(numbers, prefix: "")
            return "\(artist) · \(album) · \(numbers.count == 1 ? "Track" : "Tracks") \(tracks)"
        case .movie:
            guard mediaID != nil, let mediaTitle else { return "No movie chosen" }
            return mediaYear.map { "\(mediaTitle) (\($0))" } ?? mediaTitle
        case .series:
            guard mediaID != nil else { return "No series chosen" }
            let title = mediaTitle ?? "Series"
            guard let seasonNumber else { return "\(title) · No season" }
            let numbers = episodes.map(\.episodeNumber).sorted()
            return "\(title) · S\(seasonNumber) · \(numbers.isEmpty ? "No episodes" : Self.ranges(numbers))"
        }
    }

    /// [1, 2, 3, 5] → "E1–E3, E5" (or "1–3, 5" with no prefix).
    static func ranges(_ numbers: [Int], prefix: String = "E") -> String {
        var parts: [String] = []
        var start = numbers[0], end = numbers[0]
        func part() -> String { start == end ? "\(prefix)\(start)" : "\(prefix)\(start)–\(prefix)\(end)" }
        for number in numbers.dropFirst() {
            if number == end + 1 { end = number; continue }
            parts.append(part())
            start = number
            end = number
        }
        parts.append(part())
        return parts.joined(separator: ", ")
    }

    /// One entry of the re-check POST body.
    public func reprocessItem(_ kind: ImportKind) -> JSONValue {
        if kind == .artist { return .object(musicItem()) }
        var item = common(kind)
        item["downloadId"] = downloadID.map(JSONValue.string) ?? .null
        if kind == .series {
            item["seasonNumber"] = seasonNumber.map { .number(Double($0)) } ?? .null
            item["releaseType"] = releaseType ?? .string("unknown")
        }
        return .object(item)
    }

    /// One entry of the ManualImport command's `files`.
    public func importItem(_ kind: ImportKind) -> JSONValue {
        if kind == .artist { return .object(musicItem()) }
        var item = common(kind)
        item["folderName"] = folderName.map(JSONValue.string) ?? .null
        item["downloadId"] = downloadID.map(JSONValue.string) ?? .null
        if kind == .series { item["releaseType"] = releaseType ?? .string("unknown") }
        return .object(item)
    }

    /// Lidarr's re-check and import entries share one shape. An unknown album or edition is
    /// null, never 0: the server looks up whatever id it is given.
    private func musicItem() -> [String: JSONValue] {
        func id(_ value: Int?) -> JSONValue { value.map { .number(Double($0)) } ?? .null }
        var item: [String: JSONValue] = [
            "path": .string(path),
            "artistId": id(mediaID),
            "albumId": id(albumID),
            "albumReleaseId": id(albumReleaseID),
            "trackIds": .array(episodes.map { .number(Double($0.id)) }),
            "releaseGroup": releaseGroup.map(JSONValue.string) ?? .null,
            "indexerFlags": .number(Double(indexerFlags)),
            "downloadId": downloadID.map(JSONValue.string) ?? .null,
            "disableReleaseSwitching": .bool(disableReleaseSwitching),
        ]
        if let quality { item["quality"] = quality }
        return item
    }

    private func common(_ kind: ImportKind) -> [String: JSONValue] {
        var item: [String: JSONValue] = [
            "path": .string(path),
            kind.mediaKey: mediaID.map { .number(Double($0)) } ?? .number(0),
            "languages": languages,
            "releaseGroup": releaseGroup.map(JSONValue.string) ?? .null,
            "indexerFlags": .number(Double(indexerFlags)),
        ]
        if let quality { item["quality"] = quality }
        if kind == .series { item["episodeIds"] = .array(episodes.map { .number(Double($0.id)) }) }
        return item
    }
}
