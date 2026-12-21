import Core
import Foundation

/// A media server Tracearr watches (`GET api/v2/public/servers`).
public struct TracearrMediaServer: Decodable, Hashable, Sendable, Identifiable {
    public enum Status: String, LenientEnum, Hashable {
        case up, down, unknown
    }

    public let id: String
    public let name: String
    public let status: Status
    /// "unauthorized" when the media server rejected Tracearr's credentials.
    public let reason: String?
    public let type: String
    /// Kept for its history only; Tracearr no longer contacts it.
    public let historical: Bool
    public let activeStreams: Int
    public let version: String?

    enum CodingKeys: String, CodingKey {
        case id = "server_id", name = "server_name", status, reason, type = "server_type", historical
        case activeStreams = "active_streams", version
    }

    public init(id: String, name: String, status: Status, reason: String? = nil, type: String = "jellyfin", historical: Bool = false, activeStreams: Int = 0, version: String? = nil) {
        self.id = id
        self.name = name
        self.status = status
        self.reason = reason
        self.type = type
        self.historical = historical
        self.activeStreams = activeStreams
        self.version = version
    }

    /// Why this server needs attention, or nil when it's fine (historical servers never do).
    public var problem: String? {
        guard !historical, status == .down else { return nil }
        return reason == "unauthorized" ? "\(name) rejected Tracearr's sign-in" : "\(name) is down"
    }
}

public struct TracearrServers: Decodable, Hashable, Sendable {
    public let servers: [TracearrMediaServer]
    public let tracearrVersion: String

    enum CodingKeys: String, CodingKey {
        case servers = "data", tracearrVersion = "tracearr_version"
    }

    public init(servers: [TracearrMediaServer], tracearrVersion: String) {
        self.servers = servers
        self.tracearrVersion = tracearrVersion
    }
}

/// How the media server sends the file to the player.
public enum TracearrDecision: String, Hashable, Sendable {
    case directPlay, directStream, transcode

    public var title: String {
        switch self {
        case .directPlay: "Direct Play"
        case .directStream: "Direct Stream"
        case .transcode: "Transcode"
        }
    }
}

/// A stream playing now (`GET api/v2/public/streams`), and the media part of a history play.
public struct TracearrStream: Decodable, Hashable, Sendable, Identifiable {
    public let id: String
    public let serverID: String
    public let serverName: String
    /// Tracearr's display name for the user; "Unknown" when the play has none.
    public let username: String
    public let userAvatarURL: String?
    /// The profile that played, on accounts with several (not the main one).
    public let profileName: String?
    public let mediaType: String
    public let mediaTitle: String
    public let showTitle: String?
    public let seasonNumber: Int?
    public let episodeNumber: Int?
    public let year: Int?
    public let artistName: String?
    public let albumName: String?
    /// Root-relative (`/api/v1/images/proxy?…`) or absolute; see `TracearrPoster.url`.
    public let posterPath: String?
    /// The whole length of the media, when known.
    public let durationMS: Int?
    public let state: String
    public let progressMS: Int
    public let startedAt: Date
    public let isTranscode: Bool
    public let videoDecision: String?
    public let audioDecision: String?
    /// kbps.
    public let bitrate: Int?
    public let resolution: String?
    public let sourceVideoCodec: String?
    public let sourceAudioCodec: String?
    public let audioChannels: String?
    public let streamVideoCodec: String?
    public let streamAudioCodec: String?
    public let device: String?
    public let player: String?
    public let product: String?
    public let platform: String?
    public let transcodeReasons: [String]
    /// The subtitle in use, for example "ENG · PGS · Burned In".
    public let subtitleTrack: String?

    enum CodingKeys: String, CodingKey {
        case id, serverID = "server_id", serverName = "server_name", username, userAvatarURL = "user_avatar_url", profile, user
        case mediaType = "media_type", mediaTitle = "media_title", showTitle = "show_title"
        case seasonNumber = "season_number", episodeNumber = "episode_number", year
        case artistName = "artist_name", albumName = "album_name", posterPath = "poster_url"
        case durationMS = "duration_ms", totalDurationMS = "total_duration_ms", state, progressMS = "progress_ms", startedAt = "started_at"
        case isTranscode = "is_transcode", videoDecision = "video_decision", audioDecision = "audio_decision", bitrate, resolution
        case sourceVideoCodec = "source_video_codec_display", sourceAudioCodec = "source_audio_codec_display"
        case audioChannels = "audio_channels_display", streamVideoCodec = "stream_video_codec_display"
        case streamAudioCodec = "stream_audio_codec_display", device, player, product, platform
        case transcodeInfo = "transcode_info", subtitleInfo = "subtitle_info"
    }

    private struct Profile: Decodable { let name: String }
    private struct User: Decodable { let username: String?; let avatar_url: String? }
    private struct TranscodeInfo: Decodable { let reasons: [String]? }
    private struct SubtitleInfo: Decodable { let decision: String?; let codec: String?; let language: String?; let forced: Bool? }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        serverID = try c.decode(String.self, forKey: .serverID)
        serverName = try c.decodeIfPresent(String.self, forKey: .serverName) ?? ""
        // Streams carry the name at the top; history plays inside `user`.
        let user = try c.decodeIfPresent(User.self, forKey: .user)
        username = try c.decodeIfPresent(String.self, forKey: .username) ?? user?.username ?? "Unknown"
        userAvatarURL = try c.decodeIfPresent(String.self, forKey: .userAvatarURL) ?? user?.avatar_url
        profileName = try c.decodeIfPresent(Profile.self, forKey: .profile)?.name
        mediaType = try c.decodeIfPresent(String.self, forKey: .mediaType) ?? "unknown"
        mediaTitle = try c.decodeIfPresent(String.self, forKey: .mediaTitle) ?? ""
        showTitle = try c.decodeIfPresent(String.self, forKey: .showTitle)
        seasonNumber = try c.lenientInt(forKey: .seasonNumber)
        episodeNumber = try c.lenientInt(forKey: .episodeNumber)
        year = try c.lenientInt(forKey: .year)
        artistName = try c.decodeIfPresent(String.self, forKey: .artistName)
        albumName = try c.decodeIfPresent(String.self, forKey: .albumName)
        posterPath = try c.decodeIfPresent(String.self, forKey: .posterPath)
        // A history play's `duration_ms` is the time watched; its media length is `total_duration_ms`.
        if c.contains(.totalDurationMS) {
            durationMS = try c.lenientInt(forKey: .totalDurationMS)
        } else {
            durationMS = try c.lenientInt(forKey: .durationMS)
        }
        state = try c.decodeIfPresent(String.self, forKey: .state) ?? "playing"
        progressMS = try c.lenientInt(forKey: .progressMS) ?? 0
        startedAt = try c.decode(Date.self, forKey: .startedAt)
        isTranscode = try c.decodeIfPresent(Bool.self, forKey: .isTranscode) ?? false
        videoDecision = try c.decodeIfPresent(String.self, forKey: .videoDecision)
        audioDecision = try c.decodeIfPresent(String.self, forKey: .audioDecision)
        bitrate = try c.lenientInt(forKey: .bitrate)
        resolution = try c.decodeIfPresent(String.self, forKey: .resolution)
        sourceVideoCodec = try c.decodeIfPresent(String.self, forKey: .sourceVideoCodec)
        sourceAudioCodec = try c.decodeIfPresent(String.self, forKey: .sourceAudioCodec)
        audioChannels = try c.decodeIfPresent(String.self, forKey: .audioChannels)
        streamVideoCodec = try c.decodeIfPresent(String.self, forKey: .streamVideoCodec)
        streamAudioCodec = try c.decodeIfPresent(String.self, forKey: .streamAudioCodec)
        device = try c.decodeIfPresent(String.self, forKey: .device)
        player = try c.decodeIfPresent(String.self, forKey: .player)
        product = try c.decodeIfPresent(String.self, forKey: .product)
        platform = try c.decodeIfPresent(String.self, forKey: .platform)
        transcodeReasons = (try? c.decodeIfPresent(TranscodeInfo.self, forKey: .transcodeInfo))??.reasons ?? []
        let subtitle = (try? c.decodeIfPresent(SubtitleInfo.self, forKey: .subtitleInfo)) ?? nil
        subtitleTrack = subtitle.flatMap { info in
            var parts = [info.language, info.codec].compactMap { $0?.isEmpty == false ? $0!.uppercased() : nil }
            if info.decision == "burn" { parts.append("Burned In") }
            if info.forced == true { parts.append("Forced") }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        }
    }

    /// The show for episodes, the track for music, the title otherwise.
    public var title: String {
        if mediaType == "episode", let showTitle, !showTitle.isEmpty { return showTitle }
        return mediaTitle
    }

    /// "S2E3 · Episode" for episodes, "Artist · Album" for music, the year for movies.
    public var subtitle: String {
        switch mediaType {
        case "episode":
            let number = seasonNumber.map { season in "S\(season)" + (episodeNumber.map { "E\($0)" } ?? "") }
            return [number, mediaTitle].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " · ")
        case "track":
            return [artistName, albumName].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " · ")
        default:
            return year.map(String.init) ?? ""
        }
    }

    /// 0 to 1, or nil when the length isn't known.
    public var progress: Double? {
        guard let durationMS, durationMS > 0 else { return nil }
        return min(1, max(0, Double(progressMS) / Double(durationMS)))
    }

    public var isPaused: Bool { state == "paused" }

    public var decision: TracearrDecision {
        let decisions = [videoDecision, audioDecision].compactMap(\.self)
        if isTranscode || decisions.contains("transcode") { return .transcode }
        if decisions.contains("copy") { return .directStream }
        return .directPlay
    }
}

/// One play in Tracearr's history (`GET api/v2/public/history`): the media, plus how much was watched.
public struct TracearrPlay: Decodable, Hashable, Sendable, Identifiable {
    public let stream: TracearrStream
    /// Time actually watched, summed over the play's segments.
    public let watchedMS: Int
    public let percentComplete: Double?
    public let stoppedAt: Date?
    public let watched: Bool
    /// The Tracearr identity, for the user filter.
    public let userID: String?

    public var id: String { stream.id }

    /// Still playing or paused. Tracearr fills in the watched time only when a play ends, so a
    /// row shows how far in it is instead.
    public var isActive: Bool { stoppedAt == nil && stream.state != "stopped" }

    /// A stream playing now, as a History row.
    public init(live stream: TracearrStream) {
        self.stream = stream
        watchedMS = 0
        percentComplete = stream.durationMS.flatMap { $0 > 0 ? min(Double(stream.progressMS) * 100 / Double($0), 100) : nil }
        stoppedAt = nil
        watched = false
        userID = nil
    }

    /// History with what's playing now on top, newest first. Tracearr's history lists a play
    /// only once it has run 2 minutes (or was watched), so plays still going are missing; a
    /// history row still going for the same user and title gives way to the live one.
    public static func mergingLive(_ live: [TracearrStream], into history: [TracearrPlay]) -> [TracearrPlay] {
        let rows = live.sorted { $0.startedAt > $1.startedAt }.map(TracearrPlay.init(live:))
        let playing = Set(live.map { "\($0.username)\u{1}\($0.mediaTitle)" })
        let ids = Set(rows.map(\.id))
        return rows + history.filter { play in
            !ids.contains(play.id) && !(play.isActive && playing.contains("\(play.stream.username)\u{1}\(play.stream.mediaTitle)"))
        }
    }

    enum CodingKeys: String, CodingKey {
        case watchedMS = "duration_ms", percentComplete = "percent_complete", stoppedAt = "stopped_at", watched, user
    }

    private struct User: Decodable { let id: String? }

    public init(from decoder: any Decoder) throws {
        stream = try TracearrStream(from: decoder)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        watchedMS = try c.lenientInt(forKey: .watchedMS) ?? 0
        percentComplete = try c.lenientDouble(forKey: .percentComplete)
        stoppedAt = try c.decodeIfPresent(Date.self, forKey: .stoppedAt)
        watched = try c.decodeIfPresent(Bool.self, forKey: .watched) ?? false
        userID = try c.decodeIfPresent(User.self, forKey: .user)?.id
    }
}

/// A page of a cursor-paged v2 list: `{data, meta: {nextCursor}}`.
public struct TracearrPage<Item: Decodable & Sendable>: Decodable, Sendable {
    public let items: [Item]
    /// nil on the last page.
    public let nextCursor: String?

    enum CodingKeys: String, CodingKey { case items = "data", meta }
    private struct Meta: Decodable { let nextCursor: String? }

    public init(items: [Item], nextCursor: String?) {
        self.items = items
        self.nextCursor = nextCursor
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = try c.decode([Item].self, forKey: .items)
        nextCursor = try c.decodeIfPresent(Meta.self, forKey: .meta)?.nextCursor
    }
}

extension TracearrPage: Equatable where Item: Equatable {}

public enum TracearrSeverity: String, LenientEnum, Hashable {
    case low, warning, high

    public static var unknown: Self { .low }
}

/// A rule that fired (`GET api/v2/public/violations`, and one by id with its actions).
public struct TracearrViolation: Decodable, Hashable, Sendable, Identifiable {
    public let id: String
    public let severity: TracearrSeverity
    public let createdAt: Date
    public let acknowledgedAt: Date?
    public let ruleName: String
    public let serverName: String
    public let username: String
    public let mediaTitle: String?
    public let ipAddress: String?
    /// Only on the single violation; empty in the list.
    public let actions: [TracearrViolationAction]

    enum CodingKeys: String, CodingKey {
        case id, severity, createdAt = "created_at", acknowledgedAt = "acknowledged_at", rule, server, user, data, actions
    }

    private struct Named: Decodable { let name: String }
    private struct User: Decodable { let username: String }
    private struct Recorded: Decodable { let mediaTitle: String?; let ipAddress: String? }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        severity = try c.decodeIfPresent(TracearrSeverity.self, forKey: .severity) ?? .low
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        acknowledgedAt = try c.decodeIfPresent(Date.self, forKey: .acknowledgedAt)
        ruleName = try c.decode(Named.self, forKey: .rule).name
        serverName = (try? c.decode(Named.self, forKey: .server).name) ?? ""
        username = (try? c.decode(User.self, forKey: .user).username) ?? "Unknown"
        // `data` is whatever the automation recorded; read only the two fields shown.
        let recorded = (try? c.decodeIfPresent(Recorded.self, forKey: .data)) ?? nil
        mediaTitle = recorded?.mediaTitle
        ipAddress = recorded?.ipAddress
        actions = try c.decodeIfPresent([TracearrViolationAction].self, forKey: .actions) ?? []
    }
}

public struct TracearrViolationAction: Decodable, Hashable, Sendable {
    public let type: String
    public let success: Bool
    public let skipped: Bool
    public let skipReason: String?
    public let errorMessage: String?
    public let executedAt: Date

    enum CodingKeys: String, CodingKey {
        case type, success, skipped, skipReason = "skip_reason", errorMessage = "error_message", executedAt = "executed_at"
    }

    /// "kill_stream" → "Kill Stream".
    public var title: String {
        type.split(separator: "_").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }
}

/// A user in Tracearr (`GET api/v2/public/users`), for the History filter.
public struct TracearrUser: Decodable, Hashable, Sendable, Identifiable {
    public let id: String
    /// The display name set in Tracearr, else the username.
    public let name: String
    /// The media server login, which is all a live stream carries.
    public let username: String

    enum CodingKeys: String, CodingKey { case id, username, identityName = "identity_name" }

    public init(id: String, name: String, username: String? = nil) {
        self.id = id
        self.name = name
        self.username = username ?? name
    }

    /// The user a stream's username belongs to: by username, else by display name.
    public static func match(_ username: String, in users: [TracearrUser]) -> TracearrUser? {
        users.first { $0.username.caseInsensitiveCompare(username) == .orderedSame }
            ?? users.first { $0.name.caseInsensitiveCompare(username) == .orderedSame }
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        let display = try c.decodeIfPresent(String.self, forKey: .identityName)
        let username = try c.decode(String.self, forKey: .username)
        name = display.flatMap { $0.isEmpty ? nil : $0 } ?? username
        self.username = username
    }
}

/// Today's numbers (`GET api/v1/public/stats/today`).
public struct TracearrToday: Decodable, Hashable, Sendable {
    public let activeStreams: Int
    public let todayPlays: Int
    public let watchTimeHours: Double
    public let alertsLast24h: Int
    public let activeUsersToday: Int

    public init(activeStreams: Int, todayPlays: Int, watchTimeHours: Double, alertsLast24h: Int, activeUsersToday: Int) {
        self.activeStreams = activeStreams
        self.todayPlays = todayPlays
        self.watchTimeHours = watchTimeHours
        self.alertsLast24h = alertsLast24h
        self.activeUsersToday = activeUsersToday
    }

    public static func + (a: Self, b: Self) -> Self {
        Self(
            activeStreams: a.activeStreams + b.activeStreams, todayPlays: a.todayPlays + b.todayPlays,
            watchTimeHours: a.watchTimeHours + b.watchTimeHours, alertsLast24h: a.alertsLast24h + b.alertsLast24h,
            activeUsersToday: a.activeUsersToday + b.activeUsersToday
        )
    }
}

/// The streams playing now and Tracearr's summary of them.
public struct TracearrStreams: Decodable, Hashable, Sendable {
    public let streams: [TracearrStream]
    public let summary: TracearrStreamSummary

    enum CodingKeys: String, CodingKey { case streams = "data", summary }

    public init(streams: [TracearrStream], summary: TracearrStreamSummary) {
        self.streams = streams
        self.summary = summary
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        streams = try c.decodeIfPresent([TracearrStream].self, forKey: .streams) ?? []
        summary = try c.decode(TracearrStreamSummary.self, forKey: .summary)
    }
}

public struct TracearrStreamSummary: Decodable, Hashable, Sendable {
    public let total: Int
    public let transcodes: Int
    public let directStreams: Int
    public let directPlays: Int
    /// Already formatted by Tracearr ("45.2 Mbps", "—" when idle).
    public let totalBitrate: String

    enum CodingKeys: String, CodingKey {
        case total, transcodes, directStreams = "direct_streams", directPlays = "direct_plays", totalBitrate = "total_bitrate"
    }

    public init(total: Int, transcodes: Int, directStreams: Int, directPlays: Int, totalBitrate: String) {
        self.total = total
        self.transcodes = transcodes
        self.directStreams = directStreams
        self.directPlays = directPlays
        self.totalBitrate = totalBitrate
    }
}

/// Where a poster lives. Tracearr's proxy paths start with "/" and are relative to Tracearr's
/// own address, which may have a base path ("https://host/tracearr/").
public enum TracearrPoster {
    public static func url(path: String?, base: URL) -> URL? {
        guard let path, !path.isEmpty else { return nil }
        if path.hasPrefix("http://") || path.hasPrefix("https://") { return URL(string: path) }
        var root = base.absoluteString
        while root.hasSuffix("/") { root.removeLast() }
        let relative = path.hasPrefix("/") ? path : "/" + path
        return URL(string: root + relative)
    }
}

extension KeyedDecodingContainer {
    /// A number Tracearr may send as a number or as a string: its history query passes some
    /// Postgres bigint columns (`progress_ms`, `total_duration_ms`) through raw, and they
    /// arrive as "8500000". Nil when missing, null or not a number.
    func lenientDouble(forKey key: Key) throws -> Double? {
        guard contains(key), try !decodeNil(forKey: key) else { return nil }
        if let number = try? decode(Double.self, forKey: key) { return number }
        if let text = try? decode(String.self, forKey: key) { return Double(text.trimmingCharacters(in: .whitespaces)) }
        return nil
    }

    func lenientInt(forKey key: Key) throws -> Int? {
        if contains(key), let exact = try? decode(Int.self, forKey: key) { return exact }
        return try lenientDouble(forKey: key).flatMap { $0.isFinite ? Int($0.rounded()) : nil }
    }
}
