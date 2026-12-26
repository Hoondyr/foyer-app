import Core
import Foundation

/// A series or movie in the user's library that a file can be matched to.
public struct ImportMediaChoice: Identifiable, Hashable, Sendable {
    public let id: Int
    public let title: String
    public let year: Int?

    public init(id: Int, title: String, year: Int?) {
        self.id = id
        self.title = title
        self.year = year
    }
}

/// One of an artist's albums, for matching a music file (Lidarr).
public struct ImportAlbum: Identifiable, Hashable, Sendable {
    public let id: Int
    public let title: String
    public let year: Int?

    public init(id: Int, title: String, year: Int?) {
        self.id = id
        self.title = title
        self.year = year
    }
}

/// Where the quality and language pickers get their lists.
public protocol QualityLanguageSource: Sendable {
    func qualities() async throws(APIError) -> [QualityOption]
    func languages() async throws(APIError) -> [LanguageOption]
}

/// What the manual import screens need from a server.
public protocol ManualImporting: QualityLanguageSource {
    var kind: ImportKind { get }
    func files(_ source: ImportSource) async throws(APIError) -> [ManualImportFile]
    /// The folders inside `path` on the server; an empty path lists its roots.
    func folders(in path: String) async throws(APIError) -> FolderListing
    /// Lets the server import everything in a folder on its own ("Import Automatically").
    func importAutomatically(folder: String) async throws(APIError) -> Int?
    func reprocess(_ files: [ManualImportFile]) async throws(APIError) -> [ManualImportFile]
    /// Starts the ManualImport command and returns its id, if the server sent one.
    func startImport(_ files: [ManualImportFile], mode: ImportMode) async throws(APIError) -> Int?
    func commandStatus(id: Int) async throws(APIError) -> CommandStatus
    func mediaChoices() async throws(APIError) -> [ImportMediaChoice]
    /// The series' episodes. Always empty for movies.
    func episodes(seriesID: Int) async throws(APIError) -> [ImportEpisode]
    /// The artist's albums, newest first (Lidarr).
    func albums(artistID: Int) async throws(APIError) -> [ImportAlbum]
    /// One album edition's tracks as episodes: disc for season, position for number (Lidarr).
    func tracks(releaseID: Int) async throws(APIError) -> [ImportEpisode]
}

extension ManualImporting {
    public func albums(artistID: Int) async throws(APIError) -> [ImportAlbum] { [] }
    public func tracks(releaseID: Int) async throws(APIError) -> [ImportEpisode] { [] }
}

/// The server's answer to a re-check, apart from the files whose names it couldn't read.
public struct RecheckResult: Sendable {
    public var files: [ManualImportFile]
    /// Paths the server refused to check. They can still be imported once they have a match.
    public var unreadablePaths: [String]

    public init(files: [ManualImportFile], unreadablePaths: [String] = []) {
        self.files = files
        self.unreadablePaths = unreadablePaths
    }
}

extension ManualImporting {
    /// Re-checks the files. Radarr and Sonarr fail the whole request when they can't parse one
    /// file's name, although their import command accepts that file, so a failed batch is split
    /// until the unreadable names are apart from the rest. Any other error is thrown.
    public func recheck(_ files: [ManualImportFile]) async throws(APIError) -> RecheckResult {
        do throws(APIError) {
            return RecheckResult(files: try await reprocess(files))
        } catch {
            guard error.isUnreadableFileName else { throw error }
            guard files.count > 1 else { return RecheckResult(files: [], unreadablePaths: files.map(\.path)) }
            let middle = files.count / 2
            let first = try await recheck(Array(files[..<middle]))
            let second = try await recheck(Array(files[middle...]))
            return RecheckResult(files: first.files + second.files, unreadablePaths: first.unreadablePaths + second.unreadablePaths)
        }
    }
}

extension APIError {
    /// Radarr's "Unable to parse movie info from path: …" and Sonarr's "Unable to parse episode info from path: …".
    var isUnreadableFileName: Bool {
        guard case let .server(status: 500, message: message?) = self else { return false }
        return message.hasPrefix("Unable to parse ") && message.contains(" info from path")
    }
}

/// Manual import over the endpoints the arrs share (v3 for Sonarr and Radarr, v1 for Lidarr).
/// Each service supplies its own library list and episode (or album and track) lists.
public struct ManagerManualImporter: ManualImporting {
    public let kind: ImportKind
    private let http: HTTPClient
    private let connection: Connection
    private let version: APIVersion
    private let loadMediaChoices: @Sendable () async throws(APIError) -> [ImportMediaChoice]
    private let loadEpisodes: @Sendable (Int) async throws(APIError) -> [ImportEpisode]
    private let loadAlbums: @Sendable (Int) async throws(APIError) -> [ImportAlbum]
    private let loadTracks: @Sendable (Int) async throws(APIError) -> [ImportEpisode]

    public init(
        kind: ImportKind, http: HTTPClient, connection: Connection, version: APIVersion = .v3,
        mediaChoices: @escaping @Sendable () async throws(APIError) -> [ImportMediaChoice],
        episodes: @escaping @Sendable (Int) async throws(APIError) -> [ImportEpisode],
        albums: @escaping @Sendable (Int) async throws(APIError) -> [ImportAlbum] = { (_: Int) async throws(APIError) -> [ImportAlbum] in [] },
        tracks: @escaping @Sendable (Int) async throws(APIError) -> [ImportEpisode] = { (_: Int) async throws(APIError) -> [ImportEpisode] in [] }
    ) {
        self.kind = kind
        self.http = http
        self.connection = connection
        self.version = version
        loadMediaChoices = mediaChoices
        loadEpisodes = episodes
        loadAlbums = albums
        loadTracks = tracks
    }

    private func send<R>(_ endpoint: Endpoint<R>) async throws(APIError) -> R {
        try await http.send(endpoint, on: connection)
    }

    public func files(_ source: ImportSource) async throws(APIError) -> [ManualImportFile] {
        try await send(ManagerAPI.manualImportFiles(source, version: version))
    }

    public func folders(in path: String) async throws(APIError) -> FolderListing {
        try await send(ManagerAPI.fileSystem(path: path, version: version))
    }

    public func importAutomatically(folder: String) async throws(APIError) -> Int? {
        try await ManagerAPI.commandID(from: send(ManagerAPI.command(.object([
            "name": .string(kind.scanCommand), "path": .string(folder),
            // Hardlink or copy, never move: the same default as Manual Import.
            "importMode": .string(ImportMode.copy.rawValue),
        ]), version: version)))
    }

    public func reprocess(_ files: [ManualImportFile]) async throws(APIError) -> [ManualImportFile] {
        guard !files.isEmpty else { return [] }
        return try await send(ManagerAPI.reprocess(files.map { $0.reprocessItem(kind) }, version: version))
    }

    public func startImport(_ files: [ManualImportFile], mode: ImportMode) async throws(APIError) -> Int? {
        let body: JSONValue = .object([
            "name": .string("ManualImport"),
            "importMode": .string(mode.rawValue),
            "files": .array(files.map { $0.importItem(kind) }),
        ])
        return try await ManagerAPI.commandID(from: send(ManagerAPI.command(body, version: version)))
    }

    public func commandStatus(id: Int) async throws(APIError) -> CommandStatus { try await send(ManagerAPI.commandStatus(id: id, version: version)) }
    public func qualities() async throws(APIError) -> [QualityOption] { try await send(ManagerAPI.qualityDefinitions(version: version)) }
    /// Music files have no languages.
    public func languages() async throws(APIError) -> [LanguageOption] {
        kind == .artist ? [] : try await send(ManagerAPI.languages(version: version))
    }
    public func mediaChoices() async throws(APIError) -> [ImportMediaChoice] { try await loadMediaChoices() }
    public func episodes(seriesID: Int) async throws(APIError) -> [ImportEpisode] { try await loadEpisodes(seriesID) }
    public func albums(artistID: Int) async throws(APIError) -> [ImportAlbum] { try await loadAlbums(artistID) }
    public func tracks(releaseID: Int) async throws(APIError) -> [ImportEpisode] { try await loadTracks(releaseID) }
}
