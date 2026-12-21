import Core
import Foundation

/// The span Stats covers. `days` is what Most Watched asks for.
public enum TracearrPeriod: String, CaseIterable, Sendable {
    case week, month, year

    public var days: Int {
        switch self {
        case .week: 7
        case .month: 30
        case .year: 365
        }
    }

    public var title: String {
        switch self {
        case .week: "Week"
        case .month: "Month"
        case .year: "Year"
        }
    }
}

/// `GET api/v1/public/activity`: how plays were delivered, when, and on what.
public struct TracearrActivity: Decodable, Equatable, Sendable {
    public struct Quality: Equatable, Sendable {
        public let directPlay, directStream, transcode, audioTranscode, total: Int
        public let directPlayPercent, directStreamPercent, transcodePercent, audioTranscodePercent: Int
    }

    /// Plays in one bucket: a day, or six hours for a week. `date` is wall-clock time in the
    /// time zone asked for, with no zone of its own.
    public struct Bucket: Equatable, Sendable {
        public let date: String
        public let count: Int

        public func date(in zone: TimeZone) -> Date? {
            let text = date.replacingOccurrences(of: " ", with: "T")
            let parts = text.split(separator: "T", maxSplits: 1)
            let day = parts.first.map { $0.split(separator: "-").compactMap { Int($0) } } ?? []
            guard day.count == 3 else { return nil }
            let time = parts.count > 1 ? parts[1].prefix(8).split(separator: ":").compactMap { Int($0) } : []
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            return calendar.date(from: DateComponents(
                year: day[0], month: day[1], day: day[2],
                hour: time.first ?? 0, minute: time.count > 1 ? time[1] : 0
            ))
        }
    }

    public struct Hour: Equatable, Sendable { public let hour: Int; public let count: Int }
    /// `day` 0 is Sunday.
    public struct Weekday: Equatable, Sendable { public let day: Int; public let name: String; public let count: Int }
    public struct Platform: Equatable, Sendable { public let name: String; public let count: Int }

    public let quality: Quality
    public let plays: [Bucket]
    public let byHour: [Hour]
    public let byWeekday: [Weekday]
    public let platforms: [Platform]

    public var hasPlays: Bool { quality.total > 0 || plays.contains { $0.count > 0 } }

    enum CodingKeys: String, CodingKey { case quality, plays, byHourOfDay, byDayOfWeek, platforms }
    private enum Keys: String, CodingKey {
        case directPlay, directStream, transcode, audioTranscode, total
        case directPlayPercent, directStreamPercent, transcodePercent, audioTranscodePercent
        case date, count, hour, day, name, platform
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let q = try c.nestedContainer(keyedBy: Keys.self, forKey: .quality)
        func n(_ key: Keys) throws -> Int { try q.lenientInt(forKey: key) ?? 0 }
        quality = Quality(
            directPlay: try n(.directPlay), directStream: try n(.directStream), transcode: try n(.transcode),
            audioTranscode: try n(.audioTranscode), total: try n(.total),
            directPlayPercent: try n(.directPlayPercent), directStreamPercent: try n(.directStreamPercent),
            transcodePercent: try n(.transcodePercent), audioTranscodePercent: try n(.audioTranscodePercent)
        )
        func rows<T>(_ key: CodingKeys, _ make: (KeyedDecodingContainer<Keys>) throws -> T) throws -> [T] {
            guard c.contains(key), try !c.decodeNil(forKey: key) else { return [] }
            var list = try c.nestedUnkeyedContainer(forKey: key)
            var out: [T] = []
            while !list.isAtEnd { out.append(try make(try list.nestedContainer(keyedBy: Keys.self))) }
            return out
        }
        plays = try rows(.plays) { Bucket(date: try $0.decode(String.self, forKey: .date), count: try $0.lenientInt(forKey: .count) ?? 0) }
        byHour = try rows(.byHourOfDay) { Hour(hour: try $0.lenientInt(forKey: .hour) ?? 0, count: try $0.lenientInt(forKey: .count) ?? 0) }
        byWeekday = try rows(.byDayOfWeek) {
            Weekday(day: try $0.lenientInt(forKey: .day) ?? 0, name: try $0.decodeIfPresent(String.self, forKey: .name) ?? "", count: try $0.lenientInt(forKey: .count) ?? 0)
        }
        platforms = try rows(.platforms) {
            let name = try $0.decodeIfPresent(String.self, forKey: .platform)?.trimmingCharacters(in: .whitespaces)
            return Platform(name: name?.isEmpty == false ? name! : "Unknown", count: try $0.lenientInt(forKey: .count) ?? 0)
        }
    }
}

/// `GET api/v2/public/libraries`.
public struct TracearrLibraries: Decodable, Sendable {
    public let libraries: [TracearrLibrary]
    enum CodingKeys: String, CodingKey { case libraries = "data" }
}

/// One library: what it holds, its size on disk and its resolution mix. The API sends no name.
public struct TracearrLibrary: Decodable, Equatable, Identifiable, Sendable {
    public enum Kind: Sendable { case movies, shows, music, other }

    public struct Resolution: Equatable, Sendable { public let name: String; public let count: Int }

    public let serverID: String
    public let libraryID: String
    public let items, movies, episodes, shows, tracks: Int
    public let totalBytes: Int64
    /// Most items first.
    public let resolutions: [Resolution]

    public var id: String { "\(serverID)/\(libraryID)" }

    public var kind: Kind {
        if movies > 0, movies >= episodes, movies >= tracks { return .movies }
        if episodes > 0 || shows > 0, episodes >= tracks { return .shows }
        if tracks > 0 { return .music }
        return .other
    }

    enum CodingKeys: String, CodingKey {
        case serverID = "server_id", libraryID = "library_id", items = "item_count", movies = "movie_count"
        case episodes = "episode_count", shows = "show_count", tracks = "track_count", totalBytes = "total_file_size", resolutions
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        serverID = try c.decodeIfPresent(String.self, forKey: .serverID) ?? ""
        libraryID = try c.decode(String.self, forKey: .libraryID)
        items = try c.lenientInt(forKey: .items) ?? 0
        movies = try c.lenientInt(forKey: .movies) ?? 0
        episodes = try c.lenientInt(forKey: .episodes) ?? 0
        shows = try c.lenientInt(forKey: .shows) ?? 0
        tracks = try c.lenientInt(forKey: .tracks) ?? 0
        // Sizes pass 2^53 only past 9 PB, so a Double is exact enough.
        totalBytes = Int64(try c.lenientDouble(forKey: .totalBytes) ?? 0)
        let mix = (try? c.decodeIfPresent([String: JSONValue].self, forKey: .resolutions)) ?? [:]
        resolutions = mix.compactMap { name, value -> Resolution? in
            let count: Int? = switch value {
            case let .number(n): Int(n)
            case let .string(s): Int(s)
            default: nil
            }
            return count.map { Resolution(name: name, count: $0) }
        }
        .sorted { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }
    }

    /// Row titles: the name the user gave a library (Tracearr's API sends none), else what it
    /// holds, numbered when several hold the same kind.
    public static func titles(_ libraries: [TracearrLibrary], names: [String: String] = [:]) -> [String] {
        var seen: [Kind: Int] = [:]
        return libraries.map { library in
            if let name = names[library.id]?.trimmingCharacters(in: .whitespaces), !name.isEmpty { return name }
            let kind = library.kind
            let base = switch kind {
            case .movies: "Movies"
            case .shows: "TV Shows"
            case .music: "Music"
            case .other: "Library"
            }
            let number = (seen[kind] ?? 0) + 1
            seen[kind] = number
            return number == 1 ? base : "\(base) \(number)"
        }
    }
}

/// A movie or show in Most Watched.
public struct TracearrTopMedia: Decodable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Sendable { case movies = "movie", shows = "show" }

    public let id: String
    public let title: String
    public let year: Int?
    public let plays: Int
    public let watchTimeMS: Int
    public let viewers: Int

    enum CodingKeys: String, CodingKey {
        case id = "media_id", title, year, plays, watchTimeMS = "watch_time_ms", viewers = "unique_users"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "Unknown"
        year = try c.lenientInt(forKey: .year)
        plays = try c.lenientInt(forKey: .plays) ?? 0
        watchTimeMS = try c.lenientInt(forKey: .watchTimeMS) ?? 0
        viewers = try c.lenientInt(forKey: .viewers) ?? 0
    }
}

/// `GET api/v2/public/users/{id}/stats`.
public struct TracearrUserStats: Decodable, Equatable, Sendable {
    public struct Window: Equatable, Sendable { public let plays: Int; public let watchTimeMS: Int }
    public struct Genre: Equatable, Sendable { public let name: String; public let plays: Int }

    public let last7: Window
    public let last30: Window
    public let allTime: Window
    public let topGenres: [Genre]

    enum CodingKeys: String, CodingKey { case windows, topGenres = "top_genres" }
    private enum WindowKeys: String, CodingKey { case last7 = "last_7", last30 = "last_30", allTime = "all_time" }
    private enum Keys: String, CodingKey { case plays, watchTimeMS = "watch_time_ms", genre }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let windows = try c.nestedContainer(keyedBy: WindowKeys.self, forKey: .windows)
        func window(_ key: WindowKeys) throws -> Window {
            guard windows.contains(key), try !windows.decodeNil(forKey: key) else { return Window(plays: 0, watchTimeMS: 0) }
            let w = try windows.nestedContainer(keyedBy: Keys.self, forKey: key)
            return Window(plays: try w.lenientInt(forKey: .plays) ?? 0, watchTimeMS: try w.lenientInt(forKey: .watchTimeMS) ?? 0)
        }
        last7 = try window(.last7)
        last30 = try window(.last30)
        allTime = try window(.allTime)
        var genres: [Genre] = []
        if c.contains(.topGenres), try !c.decodeNil(forKey: .topGenres) {
            var list = try c.nestedUnkeyedContainer(forKey: .topGenres)
            while !list.isAtEnd {
                let g = try list.nestedContainer(keyedBy: Keys.self)
                genres.append(Genre(name: try g.decodeIfPresent(String.self, forKey: .genre) ?? "Unknown", plays: try g.lenientInt(forKey: .plays) ?? 0))
            }
        }
        topGenres = genres
    }
}

/// `GET api/v2/public/media/{id}`: a title and the libraries it's in, for its poster.
public struct TracearrMedia: Decodable, Equatable, Sendable {
    public struct Copy: Decodable, Equatable, Sendable {
        public let serverID: String
        public let serverType: String
        public let ratingKey: String
        public let removedAt: String?

        enum CodingKeys: String, CodingKey {
            case serverID = "server_id", serverType = "server_type", ratingKey = "rating_key", removedAt = "removed_at"
        }
    }

    public let id: String
    public let availability: [Copy]

    enum CodingKeys: String, CodingKey { case id, availability }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        availability = (try? c.decodeIfPresent([Copy].self, forKey: .availability)) ?? []
    }

    /// The media server's own poster path for an item, which Tracearr's image proxy fetches.
    public static func posterPath(serverType: String, ratingKey: String) -> String? {
        switch serverType {
        case "jellyfin", "emby": "/Items/\(ratingKey)/Images/Primary"
        case "plex": "/library/metadata/\(ratingKey)/thumb"
        default: nil
        }
    }

    /// The poster from a library the title is still in, through Tracearr's image proxy (no key).
    public func posterURL(base: URL) -> URL? {
        let copies = availability.filter { $0.removedAt == nil } + availability.filter { $0.removedAt != nil }
        guard let copy = copies.first(where: { Self.posterPath(serverType: $0.serverType, ratingKey: $0.ratingKey) != nil }),
              let path = Self.posterPath(serverType: copy.serverType, ratingKey: copy.ratingKey),
              var components = URLComponents(url: base.appending(path: "api/v1/images/proxy"), resolvingAgainstBaseURL: false)
        else { return nil }
        components.queryItems = [
            URLQueryItem(name: "server", value: copy.serverID), URLQueryItem(name: "url", value: path),
            URLQueryItem(name: "width", value: "120"), URLQueryItem(name: "height", value: "180"),
            URLQueryItem(name: "fallback", value: "poster"),
        ]
        return components.url
    }
}
