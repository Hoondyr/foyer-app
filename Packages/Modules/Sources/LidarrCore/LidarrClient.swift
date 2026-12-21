import Core
import Foundation
import LibraryManagerCore

/// Everything the Lidarr screens need. Views and models depend on this protocol so tests can fake it.
public protocol LidarrServicing: TagSource, QualityLanguageSource {
    func artists() async throws(APIError) -> [Artist]
    func artist(id: Int) async throws(APIError) -> Artist
    func albums(artistID: Int) async throws(APIError) -> [Album]
    func album(id: Int) async throws(APIError) -> Album
    func tracks(albumID: Int) async throws(APIError) -> [Track]
    func setArtistMonitored(id: Int, _ monitored: Bool) async throws(APIError)
    func setAlbumsMonitored(ids: [Int], _ monitored: Bool) async throws(APIError)
    /// ArtistSearch: every monitored album of the artist.
    @discardableResult func searchArtist(id: Int) async throws(APIError) -> Int?
    @discardableResult func searchAlbums(ids: [Int]) async throws(APIError) -> Int?
    /// RefreshArtist (refresh and rescan); returns the command id.
    func refreshArtist(id: Int) async throws(APIError) -> Int?
    func deleteArtist(id: Int, deleteFiles: Bool, addImportListExclusion: Bool) async throws(APIError)
    /// PUT artist/{id}?moveFiles= with only the draft's changed fields replaced.
    func updateArtist(id: Int, _ draft: ArtistEditDraft, moveFiles: Bool) async throws(APIError)
    func lookup(term: String) async throws(APIError) -> [ArtistLookup]
    func add(_ lookup: ArtistLookup, options: ArtistAddOptions) async throws(APIError) -> Artist
    func qualityProfiles() async throws(APIError) -> [QualityProfile]
    func metadataProfiles() async throws(APIError) -> [MetadataProfile]
    func rootFolders() async throws(APIError) -> [RootFolder]
    func status() async throws(APIError) -> SystemStatus
    func commandStatus(id: Int) async throws(APIError) -> CommandStatus
    /// Starts RefreshMonitoredDownloads (the web UI's Queue refresh) and returns its id.
    func refreshMonitoredDownloads() async throws(APIError) -> Int?
    func calendar(start: Date, end: Date) async throws(APIError) -> [Album]
    func queue() async throws(APIError) -> [LidarrQueueRecord]
    /// GET queue/details for one artist: what the artist and album screens show as downloading.
    func queueDetails(artistID: Int) async throws(APIError) -> [LidarrQueueRecord]
    func removeQueueItem(id: Int, blocklist: Bool) async throws(APIError)
    /// One page of every artist's history, newest first.
    func history(page: Int, pageSize: Int, eventTypes: [Int]) async throws(APIError) -> PagedRecords<LidarrHistoryRecord>
    /// The artist's history, or one album's when `albumID` is set.
    func history(artistID: Int, albumID: Int?) async throws(APIError) -> [LidarrHistoryRecord]
    func markHistoryFailed(id: Int) async throws(APIError)

    // 14b: files, rename, releases, Missing and the mass editor.
    func trackFiles(artistID: Int) async throws(APIError) -> [MediaFile]
    func trackFiles(albumID: Int) async throws(APIError) -> [MediaFile]
    func updateTrackFiles(_ files: [MediaFile], _ edit: FileEdit) async throws(APIError)
    func deleteTrackFiles(ids: [Int]) async throws(APIError)
    func renamePreviews(artistID: Int) async throws(APIError) -> [RenamePreview]
    @discardableResult func renameFiles(artistID: Int, fileIDs: [Int]) async throws(APIError) -> Int?
    @discardableResult func refreshAlbum(id: Int) async throws(APIError) -> Int?
    func releases(albumID: Int) async throws(APIError) -> [Release]
    func grab(_ release: Release) async throws(APIError)
    func missing(page: Int, pageSize: Int) async throws(APIError) -> PagedRecords<Album>
    @discardableResult func searchAllMissing() async throws(APIError) -> Int?
    func bulkEdit(ids: [Int], _ edit: ArtistBulkEdit) async throws(APIError)
    func bulkDelete(ids: [Int], deleteFiles: Bool, addImportListExclusion: Bool) async throws(APIError)
}

public struct LidarrClient: LidarrServicing {
    public let http: HTTPClient
    public let connection: Connection
    static let version = APIVersion.v1

    public init(http: HTTPClient, connection: Connection) {
        self.http = http
        self.connection = connection
    }

    private func send<R>(_ endpoint: Endpoint<R>) async throws(APIError) -> R {
        try await http.send(endpoint, on: connection)
    }

    private func command(_ fields: [String: JSONValue]) async throws(APIError) -> Int? {
        try await ManagerAPI.commandID(from: send(ManagerAPI.command(.object(fields), version: Self.version)))
    }

    private static func ids(_ ids: [Int]) -> JSONValue { .array(ids.map { .number(Double($0)) }) }

    public func artists() async throws(APIError) -> [Artist] { try await send(.json(.get, "api/v1/artist")) }
    public func artist(id: Int) async throws(APIError) -> Artist { try await send(.json(.get, "api/v1/artist/\(id)")) }

    public func albums(artistID: Int) async throws(APIError) -> [Album] {
        try await send(.json(.get, "api/v1/album", query: [URLQueryItem(name: "artistId", value: "\(artistID)")]))
    }

    public func album(id: Int) async throws(APIError) -> Album { try await send(.json(.get, "api/v1/album/\(id)")) }

    public func tracks(albumID: Int) async throws(APIError) -> [Track] {
        try await send(.json(.get, "api/v1/track", query: [URLQueryItem(name: "albumId", value: "\(albumID)")]))
    }

    public func setArtistMonitored(id: Int, _ monitored: Bool) async throws(APIError) {
        try await http.patch("api/v1/artist/\(id)", on: connection) { $0["monitored"] = .bool(monitored) }
    }

    public func setAlbumsMonitored(ids: [Int], _ monitored: Bool) async throws(APIError) {
        guard !ids.isEmpty else { return }
        _ = try await send(Endpoint<JSONValue>.raw(.put, "api/v1/album/monitor", body: JSONValue.object([
            "albumIds": Self.ids(ids), "monitored": .bool(monitored),
        ])))
    }

    @discardableResult
    public func searchArtist(id: Int) async throws(APIError) -> Int? {
        try await command(["name": .string("ArtistSearch"), "artistId": .number(Double(id))])
    }

    @discardableResult
    public func searchAlbums(ids: [Int]) async throws(APIError) -> Int? {
        guard !ids.isEmpty else { return nil }
        return try await command(["name": .string("AlbumSearch"), "albumIds": Self.ids(ids)])
    }

    public func refreshArtist(id: Int) async throws(APIError) -> Int? {
        try await command(["name": .string("RefreshArtist"), "artistId": .number(Double(id))])
    }

    public func deleteArtist(id: Int, deleteFiles: Bool, addImportListExclusion: Bool) async throws(APIError) {
        _ = try await send(Endpoint<EmptyResponse>.empty(.delete, "api/v1/artist/\(id)", query: [
            URLQueryItem(name: "deleteFiles", value: deleteFiles ? "true" : "false"),
            URLQueryItem(name: "addImportListExclusion", value: addImportListExclusion ? "true" : "false"),
        ]))
    }

    public func updateArtist(id: Int, _ draft: ArtistEditDraft, moveFiles: Bool) async throws(APIError) {
        try await http.patch("api/v1/artist/\(id)", query: [URLQueryItem(name: "moveFiles", value: moveFiles ? "true" : "false")], on: connection) {
            $0 = draft.apply(to: $0)
        }
    }

    public func lookup(term: String) async throws(APIError) -> [ArtistLookup] {
        let raw = try await send(Endpoint<JSONValue>.raw(.get, "api/v1/artist/lookup", query: [URLQueryItem(name: "term", value: term)]))
        guard case let .array(items) = raw else { return [] }
        return items.compactMap { try? ArtistLookup(raw: $0) }
    }

    public func add(_ lookup: ArtistLookup, options: ArtistAddOptions) async throws(APIError) -> Artist {
        var body = lookup.raw
        body["qualityProfileId"] = .number(Double(options.qualityProfileID))
        body["metadataProfileId"] = .number(Double(options.metadataProfileID))
        body["rootFolderPath"] = .string(options.rootFolderPath)
        body["monitored"] = .bool(options.monitor != .none)
        body["monitorNewItems"] = .string(options.monitorNewItems.rawValue)
        body["tags"] = Self.ids(options.tags)
        body["addOptions"] = .object([
            "monitor": .string(options.monitor.rawValue),
            "searchForMissingAlbums": .bool(options.searchNow),
        ])
        return try await send(.json(.post, "api/v1/artist", body: body))
    }

    public func qualityProfiles() async throws(APIError) -> [QualityProfile] { try await send(ManagerAPI.qualityProfiles(version: Self.version)) }
    public func metadataProfiles() async throws(APIError) -> [MetadataProfile] { try await send(.json(.get, "api/v1/metadataprofile")) }
    public func rootFolders() async throws(APIError) -> [RootFolder] { try await send(ManagerAPI.rootFolders(version: Self.version)) }
    public func status() async throws(APIError) -> SystemStatus { try await send(ManagerAPI.systemStatus(version: Self.version)) }
    public func refreshMonitoredDownloads() async throws(APIError) -> Int? {
        try await ManagerAPI.commandID(from: send(ManagerAPI.command(.object(["name": .string("RefreshMonitoredDownloads")]), version: Self.version)))
    }

    public func commandStatus(id: Int) async throws(APIError) -> CommandStatus { try await send(ManagerAPI.commandStatus(id: id, version: Self.version)) }
    public func tags() async throws(APIError) -> [MediaTag] { try await send(ManagerAPI.tags(version: Self.version)) }
    public func createTag(label: String) async throws(APIError) -> MediaTag { try await send(ManagerAPI.createTag(label: label, version: Self.version)) }

    public func calendar(start: Date, end: Date) async throws(APIError) -> [Album] {
        try await send(.json(.get, "api/v1/calendar", query: [
            URLQueryItem(name: "start", value: start.formatted(.iso8601)),
            URLQueryItem(name: "end", value: end.formatted(.iso8601)),
            URLQueryItem(name: "includeArtist", value: "true"),
            URLQueryItem(name: "unmonitored", value: "false"),
        ]))
    }

    public func queue() async throws(APIError) -> [LidarrQueueRecord] {
        let page: QueuePage<LidarrQueueRecord> = try await send(.json(.get, "api/v1/queue", query: [
            URLQueryItem(name: "page", value: "1"),
            URLQueryItem(name: "pageSize", value: "500"),
            URLQueryItem(name: "includeArtist", value: "true"),
            URLQueryItem(name: "includeAlbum", value: "true"),
            // Downloads the server couldn't match to an artist, like the web UI shows.
            URLQueryItem(name: "includeUnknownArtistItems", value: "true"),
        ]))
        return page.records
    }

    public func queueDetails(artistID: Int) async throws(APIError) -> [LidarrQueueRecord] {
        try await send(.json(.get, "api/v1/queue/details", query: [
            URLQueryItem(name: "artistId", value: String(artistID)),
            // The top-level albumId is enough; Lidarr would embed the whole album by default.
            URLQueryItem(name: "includeAlbum", value: "false"),
        ]))
    }

    public func removeQueueItem(id: Int, blocklist: Bool) async throws(APIError) {
        _ = try await send(ManagerAPI.deleteQueueItem(id: id, blocklist: blocklist, version: Self.version))
    }
}
