import Core
import Foundation
import LibraryManagerCore

public protocol RadarrServicing: QualityLanguageSource, TagSource {
    func movies() async throws(APIError) -> [Movie]
    func movie(id: Int) async throws(APIError) -> Movie
    func setMovieMonitored(id: Int, _ monitored: Bool) async throws(APIError)
    @discardableResult func searchMovie(id: Int) async throws(APIError) -> Int?
    func deleteMovie(id: Int, deleteFiles: Bool) async throws(APIError)
    func lookup(term: String) async throws(APIError) -> [MovieLookup]
    func add(_ lookup: MovieLookup, qualityProfileID: Int, rootFolderPath: String, monitored: Bool, minimumAvailability: MinimumAvailability, searchNow: Bool) async throws(APIError) -> Movie
    func calendar(start: Date, end: Date) async throws(APIError) -> [Movie]
    func queue() async throws(APIError) -> [RadarrQueueRecord]
    /// GET queue/details for one movie: what its detail screen shows as downloading.
    func queueDetails(movieID: Int) async throws(APIError) -> [RadarrQueueRecord]
    func removeQueueItem(id: Int, blocklist: Bool) async throws(APIError)
    func qualityProfiles() async throws(APIError) -> [QualityProfile]
    func rootFolders() async throws(APIError) -> [RootFolder]
    func status() async throws(APIError) -> SystemStatus
    func commandStatus(id: Int) async throws(APIError) -> CommandStatus
    /// Starts RefreshMonitoredDownloads (the web UI's Queue refresh) and returns its id.
    func refreshMonitoredDownloads() async throws(APIError) -> Int?
    func releases(movieID: Int) async throws(APIError) -> [Release]
    func grab(_ release: Release) async throws(APIError)
    func movieFiles(movieID: Int) async throws(APIError) -> [MovieFile]
    func extraFiles(movieID: Int) async throws(APIError) -> [ExtraFile]
    func deleteMovieFiles(ids: [Int]) async throws(APIError)
    /// PUT movie/editor: one change for many movies.
    func editMovies(ids: [Int], _ edit: MovieBulkEdit) async throws(APIError)
    /// DELETE movie/editor: removes many movies from the library.
    func deleteMovies(ids: [Int], deleteFiles: Bool, addImportExclusion: Bool) async throws(APIError)
    /// PUT movie/{id}?moveFiles= with only the draft's changed fields replaced.
    func updateMovie(id: Int, _ draft: MovieEditDraft, moveFiles: Bool) async throws(APIError)
    func renamePreview(movieID: Int) async throws(APIError) -> [RenamePreview]
    /// Starts the RenameFiles command and returns its id. Sends nothing for no files.
    func renameFiles(movieID: Int, fileIDs: [Int]) async throws(APIError) -> Int?
    /// Starts RefreshMovie (refresh and rescan) and returns its id.
    func refreshMovie(id: Int) async throws(APIError) -> Int?
    func updateMovieFiles(ids: [Int], with edit: FileEdit) async throws(APIError)
    /// One page of every movie's history, newest first.
    func history(page: Int, pageSize: Int, eventTypes: [Int]) async throws(APIError) -> PagedRecords<RadarrHistoryRecord>
    func history(movieID: Int) async throws(APIError) -> [RadarrHistoryRecord]
    /// POST history/failed/{id}.
    func markHistoryFailed(id: Int) async throws(APIError)
    /// One page of Wanted → Missing.
    func missing(page: Int, pageSize: Int) async throws(APIError) -> PagedRecords<Movie>
    /// MissingMoviesSearch for everything missing.
    @discardableResult func searchAllMissing() async throws(APIError) -> Int?
}

public struct RadarrClient: RadarrServicing {
    public let http: HTTPClient
    public let connection: Connection

    public init(http: HTTPClient, connection: Connection) {
        self.http = http
        self.connection = connection
    }

    private func send<R>(_ endpoint: Endpoint<R>) async throws(APIError) -> R {
        try await http.send(endpoint, on: connection)
    }

    public func movies() async throws(APIError) -> [Movie] { try await send(.json(.get, "api/v3/movie")) }

    public func movie(id: Int) async throws(APIError) -> Movie { try await send(.json(.get, "api/v3/movie/\(id)")) }

    public func movieFiles(movieID: Int) async throws(APIError) -> [MovieFile] {
        try await send(.json(.get, "api/v3/moviefile", query: [URLQueryItem(name: "movieId", value: "\(movieID)")]))
    }

    public func extraFiles(movieID: Int) async throws(APIError) -> [ExtraFile] {
        try await send(.json(.get, "api/v3/extrafile", query: [URLQueryItem(name: "movieId", value: "\(movieID)")]))
    }

    public func updateMovieFiles(ids: [Int], with edit: FileEdit) async throws(APIError) {
        try await http.updateFiles(.movieFile, ids: ids, with: edit, on: connection)
    }

    public func qualities() async throws(APIError) -> [QualityOption] { try await send(ManagerAPI.qualityDefinitions()) }
    public func languages() async throws(APIError) -> [LanguageOption] { try await send(ManagerAPI.languages()) }

    public func renamePreview(movieID: Int) async throws(APIError) -> [RenamePreview] {
        try await send(.json(.get, "api/v3/rename", query: [URLQueryItem(name: "movieId", value: "\(movieID)")]))
    }

    public func renameFiles(movieID: Int, fileIDs: [Int]) async throws(APIError) -> Int? {
        guard !fileIDs.isEmpty else { return nil }
        return try await ManagerAPI.commandID(from: send(ManagerAPI.command(.object([
            "name": .string("RenameFiles"), "movieId": .number(Double(movieID)), "files": .array(fileIDs.map { .number(Double($0)) }),
        ]))))
    }

    public func refreshMovie(id: Int) async throws(APIError) -> Int? {
        try await ManagerAPI.commandID(from: send(ManagerAPI.command(.object(["name": .string("RefreshMovie"), "movieIds": .array([.number(Double(id))])]))))
    }

    public func updateMovie(id: Int, _ draft: MovieEditDraft, moveFiles: Bool) async throws(APIError) {
        try await http.patch("api/v3/movie/\(id)", query: [URLQueryItem(name: "moveFiles", value: moveFiles ? "true" : "false")], on: connection) {
            $0 = draft.apply(to: $0)
        }
    }

    public func tags() async throws(APIError) -> [MediaTag] { try await send(ManagerAPI.tags()) }
    public func createTag(label: String) async throws(APIError) -> MediaTag { try await send(ManagerAPI.createTag(label: label)) }

    public func editMovies(ids: [Int], _ edit: MovieBulkEdit) async throws(APIError) {
        _ = try await send(ManagerAPI.editor("movie", edit.body(ids: ids)))
    }

    /// Radarr names the exclusion flag `addImportExclusion` (Sonarr: `addImportListExclusion`).
    public func deleteMovies(ids: [Int], deleteFiles: Bool, addImportExclusion: Bool) async throws(APIError) {
        _ = try await send(ManagerAPI.deleteEditor("movie", .object([
            "movieIds": .array(ids.map { .number(Double($0)) }),
            "deleteFiles": .bool(deleteFiles),
            "addImportExclusion": .bool(addImportExclusion),
        ])))
    }

    public func deleteMovieFiles(ids: [Int]) async throws(APIError) {
        try await http.deleteFiles(.movieFile, ids: ids, on: connection)
    }

    public func setMovieMonitored(id: Int, _ monitored: Bool) async throws(APIError) {
        try await http.patch("api/v3/movie/\(id)", on: connection) { $0["monitored"] = .bool(monitored) }
    }

    @discardableResult
    public func searchMovie(id: Int) async throws(APIError) -> Int? {
        try await ManagerAPI.commandID(from: send(ManagerAPI.command(.object(["name": .string("MoviesSearch"), "movieIds": .array([.number(Double(id))])]))))
    }

    public func deleteMovie(id: Int, deleteFiles: Bool) async throws(APIError) {
        _ = try await send(Endpoint<EmptyResponse>.empty(.delete, "api/v3/movie/\(id)", query: [
            URLQueryItem(name: "deleteFiles", value: deleteFiles ? "true" : "false"),
        ]))
    }

    public func lookup(term: String) async throws(APIError) -> [MovieLookup] {
        let raw = try await send(Endpoint<JSONValue>.raw(.get, "api/v3/movie/lookup", query: [URLQueryItem(name: "term", value: term)]))
        guard case let .array(items) = raw else { return [] }
        return items.compactMap { try? MovieLookup(raw: $0) }
    }

    public func add(
        _ lookup: MovieLookup, qualityProfileID: Int, rootFolderPath: String,
        monitored: Bool, minimumAvailability: MinimumAvailability, searchNow: Bool
    ) async throws(APIError) -> Movie {
        var body = lookup.raw
        body["qualityProfileId"] = .number(Double(qualityProfileID))
        body["rootFolderPath"] = .string(rootFolderPath)
        body["monitored"] = .bool(monitored)
        body["minimumAvailability"] = .string(minimumAvailability.rawValue)
        body["addOptions"] = .object(["searchForMovie": .bool(searchNow)])
        return try await send(.json(.post, "api/v3/movie", body: body))
    }

    public func calendar(start: Date, end: Date) async throws(APIError) -> [Movie] {
        try await send(.json(.get, "api/v3/calendar", query: [
            URLQueryItem(name: "start", value: start.formatted(.iso8601)),
            URLQueryItem(name: "end", value: end.formatted(.iso8601)),
            URLQueryItem(name: "unmonitored", value: "false"),
        ]))
    }

    public func queue() async throws(APIError) -> [RadarrQueueRecord] {
        let page: QueuePage<RadarrQueueRecord> = try await send(.json(.get, "api/v3/queue", query: [
            URLQueryItem(name: "page", value: "1"),
            URLQueryItem(name: "pageSize", value: "500"),
            URLQueryItem(name: "includeMovie", value: "true"),
            // Downloads the server couldn't match to a movie, like the web UI shows.
            URLQueryItem(name: "includeUnknownMovieItems", value: "true"),
        ]))
        return page.records
    }

    public func queueDetails(movieID: Int) async throws(APIError) -> [RadarrQueueRecord] {
        try await send(.json(.get, "api/v3/queue/details", query: [URLQueryItem(name: "movieId", value: String(movieID))]))
    }

    public func removeQueueItem(id: Int, blocklist: Bool) async throws(APIError) {
        _ = try await send(ManagerAPI.deleteQueueItem(id: id, blocklist: blocklist))
    }

    public func qualityProfiles() async throws(APIError) -> [QualityProfile] { try await send(ManagerAPI.qualityProfiles()) }
    public func rootFolders() async throws(APIError) -> [RootFolder] { try await send(ManagerAPI.rootFolders()) }
    public func status() async throws(APIError) -> SystemStatus { try await send(ManagerAPI.systemStatus()) }

    public func refreshMonitoredDownloads() async throws(APIError) -> Int? {
        try await ManagerAPI.commandID(from: send(ManagerAPI.command(.object(["name": .string("RefreshMonitoredDownloads")]))))
    }

    public func commandStatus(id: Int) async throws(APIError) -> CommandStatus { try await send(ManagerAPI.commandStatus(id: id)) }

    public func releases(movieID: Int) async throws(APIError) -> [Release] {
        try await send(ManagerAPI.releases([URLQueryItem(name: "movieId", value: String(movieID))]))
    }

    public func grab(_ release: Release) async throws(APIError) { _ = try await send(ManagerAPI.grab(release)) }
}

extension RadarrServicing {
    /// Adds a monitored movie.
    public func add(
        _ lookup: MovieLookup, qualityProfileID: Int, rootFolderPath: String,
        minimumAvailability: MinimumAvailability, searchNow: Bool
    ) async throws(APIError) -> Movie {
        try await add(lookup, qualityProfileID: qualityProfileID, rootFolderPath: rootFolderPath,
                      monitored: true, minimumAvailability: minimumAvailability, searchNow: searchNow)
    }
}

extension RadarrClient {
    /// Manual import matched against this server's movies.
    public func manualImporter() -> ManagerManualImporter {
        let client = self
        return ManagerManualImporter(
            kind: .movie, http: http, connection: connection,
            mediaChoices: { () async throws(APIError) -> [ImportMediaChoice] in
                try await client.movies()
                    .sorted { ($0.sortTitle ?? $0.title).localizedStandardCompare($1.sortTitle ?? $1.title) == .orderedAscending }
                    .map { ImportMediaChoice(id: $0.id, title: $0.title, year: $0.year) }
            },
            episodes: { (_: Int) async throws(APIError) -> [ImportEpisode] in [] }
        )
    }
}
