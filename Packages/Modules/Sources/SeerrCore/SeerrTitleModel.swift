import Core
import Foundation
import Observation

/// A title's state as Seerr's web UI shows it, with its colour.
public enum SeerrTitleStatus: Equatable, Sendable {
    case available, partlyAvailable, processing, pending, requested, notRequested, blocklisted

    public init(_ info: SeerrMediaInfo?, is4k: Bool = false) {
        guard let info else {
            self = .notRequested
            return
        }
        switch is4k ? info.status4k : info.status {
        case .available: self = .available
        case .partiallyAvailable: self = .partlyAvailable
        case .processing: self = .processing
        case .pending: self = .pending
        case .blocklisted: self = .blocklisted
        case .unknown, .deleted:
            let open = info.requests.contains { $0.is4k == is4k && ($0.status == .pending || $0.status == .approved) }
            self = open ? .requested : .notRequested
        }
    }

    public var label: String? {
        switch self {
        case .available: "Available"
        case .partlyAvailable: "Partly Available"
        case .processing: "Processing"
        case .pending: "Pending"
        case .requested: "Requested"
        case .blocklisted: "Blocklisted"
        case .notRequested: nil
        }
    }

    /// Seerr's own colours: green available, purple requested, yellow pending, red blocked.
    public var colorName: String {
        switch self {
        case .available, .partlyAvailable: "green"
        case .processing, .requested: "purple"
        case .pending: "yellow"
        case .blocklisted: "red"
        case .notRequested: "gray"
        }
    }
}

/// A request's own status for its row: label and colour, as Seerr's request list shows it.
public enum SeerrRequestBadge {
    public static func label(_ request: SeerrRequest) -> String {
        switch request.status {
        case .pending: "Pending"
        case .declined: "Declined"
        case .failed: "Failed"
        case .completed: "Available"
        case .approved:
            switch request.is4k ? request.media?.status4k : request.media?.status {
            case .available?: "Available"
            case .partiallyAvailable?: "Partly Available"
            default: "Processing"
            }
        case .unknown: "Unknown"
        }
    }

    public static func colorName(_ request: SeerrRequest) -> String {
        switch label(request) {
        case "Pending": "yellow"
        case "Declined", "Failed": "red"
        case "Available", "Partly Available": "green"
        case "Processing": "purple"
        default: "gray"
        }
    }
}

/// A title screen: the title, what can still be requested, and sending a request.
@MainActor
@Observable
public final class SeerrTitleModel {
    public private(set) var title: Loadable<SeerrTitle> = .idle
    public private(set) var servers: [SeerrArrServer] = []
    public private(set) var sending = false
    /// Rotten Tomatoes and IMDb, when Seerr has them; the screen does without.
    public private(set) var ratings: SeerrRatings?

    @ObservationIgnored public let server: SeerrServer
    @ObservationIgnored public let id: SeerrTitleID

    public init(server: SeerrServer, id: SeerrTitleID) {
        self.server = server
        self.id = id
    }

    public func load() async {
        let previous = title.value
        title = .loading(previous: previous)
        let (client, id) = (server.client, id)
        let found = await SeerrServer.result { () throws(APIError) in try await client.title(id) }
        let arr = await SeerrServer.result { () throws(APIError) in try await client.arrServers(id.type) }
        switch found {
        case let .success(value):
            title = .loaded(value)
            if case let .success(list) = arr { servers = list }
            if case let .success(scores) = await SeerrServer.result({ () throws(APIError) in try await client.ratings(id) }), !scores.isEmpty {
                ratings = scores
            }
        case .failure(.cancelled):
            title = .restoring(previous)
        case let .failure(error):
            title = .failed(error, previous: previous)
        }
    }

    public var has4KServer: Bool { servers.contains(where: \.is4k) }

    /// Seasons (not specials) neither requested nor on the server yet, in the given quality.
    public func requestable(is4k: Bool = false) -> [Int] {
        guard let title = title.value, title.id.type == .tv else { return [] }
        let info = title.mediaInfo
        let taken = Set((info?.seasons ?? []).filter { season in
            let status = is4k ? season.status4k : season.status
            return status != .unknown && status != .deleted
        }.map(\.seasonNumber))
        let asked = Set((info?.requests ?? [])
            .filter { $0.is4k == is4k && $0.status != .declined && $0.status != .failed }
            .flatMap(\.seasons))
        return title.seasons.map(\.seasonNumber).filter { $0 > 0 && !taken.contains($0) && !asked.contains($0) }.sorted()
    }

    public func canRequest(is4k: Bool = false) -> Bool {
        guard let title = title.value else { return false }
        if is4k, !has4KServer { return false }
        if title.id.type == .tv { return !requestable(is4k: is4k).isEmpty }
        return SeerrTitleStatus(title.mediaInfo, is4k: is4k) == .notRequested
    }

    /// Why Request is off for a show that has nothing left to ask for.
    public var allSeasonsRequestedNote: String? {
        guard let title = title.value, title.id.type == .tv, requestable().isEmpty else { return nil }
        return "All seasons requested"
    }

    /// A draft on the default server for that quality, with every requestable season ticked.
    public func makeDraft(is4k: Bool) -> SeerrRequestDraft {
        let pool = servers.filter { $0.is4k == is4k }
        let server = pool.first(where: \.isDefault) ?? pool.first
        return SeerrRequestDraft(seasons: Set(requestable(is4k: is4k)), is4k: is4k, server: server, defaultServer: server)
    }

    public func send(_ draft: SeerrRequestDraft) async -> SeerrActionResult {
        guard let title = title.value, !sending else { return .cancelled }
        sending = true
        defer { sending = false }
        let client = server.client
        let request = draft.request(for: title)
        switch await SeerrServer.result({ () throws(APIError) in try await client.request(request) }) {
        case .success:
            await load()
            return .done("Requested \(title.name)")
        case .failure(.cancelled):
            return .cancelled
        case let .failure(error):
            return .failed(error.userMessage)
        }
    }
}

/// The request sheet's choices. Overrides go out only where they differ from the default
/// server's own defaults, so Seerr decides the rest.
public struct SeerrRequestDraft: Equatable, Sendable {
    public var seasons: Set<Int>
    public var is4k: Bool
    public var server: SeerrArrServer?
    public var profileID: Int?
    public var rootFolder: String?
    public var languageProfileID: Int?
    /// The server Seerr would pick on its own for this quality.
    public let defaultServer: SeerrArrServer?

    public init(
        seasons: Set<Int>, is4k: Bool, server: SeerrArrServer?, defaultServer: SeerrArrServer?,
        profileID: Int? = nil, rootFolder: String? = nil, languageProfileID: Int? = nil
    ) {
        self.seasons = seasons
        self.is4k = is4k
        self.server = server
        self.defaultServer = defaultServer
        self.profileID = profileID ?? server?.activeProfileId
        self.rootFolder = rootFolder ?? server?.activeDirectory
        self.languageProfileID = languageProfileID ?? server?.activeLanguageProfileId
    }

    /// Picks another server and starts on that server's defaults.
    public mutating func choose(_ server: SeerrArrServer) {
        self.server = server
        profileID = server.activeProfileId
        rootFolder = server.activeDirectory
        languageProfileID = server.activeLanguageProfileId
    }

    /// Nothing changed: no overrides. Anything changed: the server and every choice go out,
    /// so Seerr never mixes our profile with another server.
    public func request(for title: SeerrTitle) -> SeerrNewRequest {
        let isTV = title.id.type == .tv
        let changed = server != nil && (
            server?.id != defaultServer?.id
                || profileID != server?.activeProfileId
                || rootFolder != server?.activeDirectory
                || (isTV && languageProfileID != server?.activeLanguageProfileId)
        )
        return SeerrNewRequest(
            type: isTV ? .tv : .movie,
            tmdbId: title.id.tmdbId,
            tvdbId: title.tvdbId ?? title.mediaInfo?.tvdbId,
            seasons: isTV ? seasons.sorted() : [],
            is4k: is4k,
            serverId: changed ? server?.id : nil,
            profileId: changed ? profileID : nil,
            rootFolder: changed ? rootFolder : nil,
            languageProfileId: changed && isTV ? languageProfileID : nil
        )
    }
}
