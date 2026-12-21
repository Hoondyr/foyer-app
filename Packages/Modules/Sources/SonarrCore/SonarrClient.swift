import Core
import Foundation
import LibraryManagerCore

/// Everything the Sonarr screens need. Views and models depend on this protocol so tests can fake it.
public protocol SonarrServicing: QualityLanguageSource, TagSource {
    func series() async throws(APIError) -> [Series]
    func series(id: Int) async throws(APIError) -> Series
    func episodes(seriesID: Int) async throws(APIError) -> [Episode]
    func episodeFiles(seriesID: Int) async throws(APIError) -> [EpisodeFile]
    func setSeriesMonitored(id: Int, _ monitored: Bool) async throws(APIError)
    func setSeasonMonitored(seriesID: Int, season: Int, _ monitored: Bool) async throws(APIError)
    func setEpisodesMonitored(ids: [Int], _ monitored: Bool) async throws(APIError)
    @discardableResult func searchSeries(id: Int) async throws(APIError) -> Int?
    @discardableResult func searchSeason(seriesID: Int, season: Int) async throws(APIError) -> Int?
    @discardableResult func searchEpisodes(ids: [Int]) async throws(APIError) -> Int?
    func deleteSeries(id: Int, deleteFiles: Bool) async throws(APIError)
    func lookup(term: String) async throws(APIError) -> [SeriesLookup]
    func add(_ lookup: SeriesLookup, qualityProfileID: Int, rootFolderPath: String, monitor: MonitorOption, seasonFolder: Bool, searchNow: Bool) async throws(APIError) -> Series
    func calendar(start: Date, end: Date) async throws(APIError) -> [Episode]
    func queue() async throws(APIError) -> [SonarrQueueRecord]
    /// GET queue/details for one series: what its detail screen shows as downloading.
    func queueDetails(seriesID: Int) async throws(APIError) -> [SonarrQueueRecord]
    func removeQueueItem(id: Int, blocklist: Bool) async throws(APIError)
    func qualityProfiles() async throws(APIError) -> [QualityProfile]
    func rootFolders() async throws(APIError) -> [RootFolder]
    func status() async throws(APIError) -> SystemStatus
    func commandStatus(id: Int) async throws(APIError) -> CommandStatus
    /// Starts RefreshMonitoredDownloads (the web UI's Queue refresh) and returns its id.
    func refreshMonitoredDownloads() async throws(APIError) -> Int?
    func releases(episodeID: Int) async throws(APIError) -> [Release]
    func releases(seriesID: Int, season: Int) async throws(APIError) -> [Release]
    func grab(_ release: Release) async throws(APIError)
    func deleteEpisodeFiles(ids: [Int]) async throws(APIError)
    /// PUT series/editor: one change for many series.
    func editSeries(ids: [Int], _ edit: SeriesBulkEdit) async throws(APIError)
    /// DELETE series/editor: removes many series from the library.
    func deleteSeries(ids: [Int], deleteFiles: Bool, addImportListExclusion: Bool) async throws(APIError)
    /// PUT series/{id}?moveFiles= with only the draft's changed fields replaced.
    func updateSeries(id: Int, _ draft: SeriesEditDraft, moveFiles: Bool) async throws(APIError)
    func renamePreview(seriesID: Int) async throws(APIError) -> [RenamePreview]
    /// Starts the RenameFiles command and returns its id. Sends nothing for no files.
    func renameFiles(seriesID: Int, fileIDs: [Int]) async throws(APIError) -> Int?
    /// Starts RefreshSeries (refresh and rescan) and returns its id.
    func refreshSeries(id: Int) async throws(APIError) -> Int?
    func updateEpisodeFiles(ids: [Int], with edit: FileEdit) async throws(APIError)
    /// One page of every series's history, newest first.
    func history(page: Int, pageSize: Int, eventTypes: [Int]) async throws(APIError) -> PagedRecords<SonarrHistoryRecord>
    func history(seriesID: Int) async throws(APIError) -> [SonarrHistoryRecord]
    func history(episodeID: Int) async throws(APIError) -> [SonarrHistoryRecord]
    /// POST history/failed/{id}.
    func markHistoryFailed(id: Int) async throws(APIError)
    /// One page of Wanted → Missing.
    func missing(page: Int, pageSize: Int) async throws(APIError) -> PagedRecords<Episode>
    /// MissingEpisodeSearch for everything missing.
    @discardableResult func searchAllMissing() async throws(APIError) -> Int?
}

public struct SonarrClient: SonarrServicing {
    public let http: HTTPClient
    public let connection: Connection

    public init(http: HTTPClient, connection: Connection) {
        self.http = http
        self.connection = connection
    }

    private func send<R>(_ endpoint: Endpoint<R>) async throws(APIError) -> R {
        try await http.send(endpoint, on: connection)
    }

    public func series() async throws(APIError) -> [Series] {
        try await send(.json(.get, "api/v3/series"))
    }

    public func series(id: Int) async throws(APIError) -> Series {
        try await send(.json(.get, "api/v3/series/\(id)"))
    }

    public func episodes(seriesID: Int) async throws(APIError) -> [Episode] {
        try await send(.json(.get, "api/v3/episode", query: [URLQueryItem(name: "seriesId", value: "\(seriesID)")]))
    }

    public func episodeFiles(seriesID: Int) async throws(APIError) -> [EpisodeFile] {
        try await send(.json(.get, "api/v3/episodefile", query: [URLQueryItem(name: "seriesId", value: "\(seriesID)")]))
    }

    public func updateEpisodeFiles(ids: [Int], with edit: FileEdit) async throws(APIError) {
        try await http.updateFiles(.episodeFile, ids: ids, with: edit, on: connection)
    }

    public func qualities() async throws(APIError) -> [QualityOption] { try await send(ManagerAPI.qualityDefinitions()) }
    public func languages() async throws(APIError) -> [LanguageOption] { try await send(ManagerAPI.languages()) }

    public func renamePreview(seriesID: Int) async throws(APIError) -> [RenamePreview] {
        try await send(.json(.get, "api/v3/rename", query: [URLQueryItem(name: "seriesId", value: "\(seriesID)")]))
    }

    public func renameFiles(seriesID: Int, fileIDs: [Int]) async throws(APIError) -> Int? {
        guard !fileIDs.isEmpty else { return nil }
        return try await ManagerAPI.commandID(from: send(ManagerAPI.command(.object([
            "name": .string("RenameFiles"), "seriesId": .number(Double(seriesID)), "files": .array(fileIDs.map { .number(Double($0)) }),
        ]))))
    }

    public func refreshSeries(id: Int) async throws(APIError) -> Int? {
        try await ManagerAPI.commandID(from: send(ManagerAPI.command(.object(["name": .string("RefreshSeries"), "seriesId": .number(Double(id))]))))
    }

    public func updateSeries(id: Int, _ draft: SeriesEditDraft, moveFiles: Bool) async throws(APIError) {
        try await http.patch("api/v3/series/\(id)", query: [URLQueryItem(name: "moveFiles", value: moveFiles ? "true" : "false")], on: connection) {
            $0 = draft.apply(to: $0)
        }
    }

    public func tags() async throws(APIError) -> [MediaTag] { try await send(ManagerAPI.tags()) }
    public func createTag(label: String) async throws(APIError) -> MediaTag { try await send(ManagerAPI.createTag(label: label)) }

    public func editSeries(ids: [Int], _ edit: SeriesBulkEdit) async throws(APIError) {
        _ = try await send(ManagerAPI.editor("series", edit.body(ids: ids)))
    }

    public func deleteSeries(ids: [Int], deleteFiles: Bool, addImportListExclusion: Bool) async throws(APIError) {
        _ = try await send(ManagerAPI.deleteEditor("series", .object([
            "seriesIds": .array(ids.map { .number(Double($0)) }),
            "deleteFiles": .bool(deleteFiles),
            "addImportListExclusion": .bool(addImportListExclusion),
        ])))
    }

    public func deleteEpisodeFiles(ids: [Int]) async throws(APIError) {
        try await http.deleteFiles(.episodeFile, ids: ids, on: connection)
    }

    public func setSeriesMonitored(id: Int, _ monitored: Bool) async throws(APIError) {
        try await http.patch("api/v3/series/\(id)", on: connection) { $0["monitored"] = .bool(monitored) }
    }

    public func setSeasonMonitored(seriesID: Int, season: Int, _ monitored: Bool) async throws(APIError) {
        try await http.patch("api/v3/series/\(seriesID)", on: connection) { series in
            guard case let .array(seasons)? = series["seasons"] else { return }
            series["seasons"] = .array(seasons.map { entry in
                var entry = entry
                if entry["seasonNumber"] == .number(Double(season)) { entry["monitored"] = .bool(monitored) }
                return entry
            })
        }
    }

    public func setEpisodesMonitored(ids: [Int], _ monitored: Bool) async throws(APIError) {
        let body: JSONValue = .object(["episodeIds": .array(ids.map { .number(Double($0)) }), "monitored": .bool(monitored)])
        _ = try await send(Endpoint<JSONValue>.raw(.put, "api/v3/episode/monitor", body: body))
    }

    @discardableResult
    public func searchSeries(id: Int) async throws(APIError) -> Int? {
        try await ManagerAPI.commandID(from: send(ManagerAPI.command(.object(["name": .string("SeriesSearch"), "seriesId": .number(Double(id))]))))
    }

    @discardableResult
    public func searchSeason(seriesID: Int, season: Int) async throws(APIError) -> Int? {
        try await ManagerAPI.commandID(from: send(ManagerAPI.command(.object([
            "name": .string("SeasonSearch"), "seriesId": .number(Double(seriesID)), "seasonNumber": .number(Double(season)),
        ]))))
    }

    @discardableResult
    public func searchEpisodes(ids: [Int]) async throws(APIError) -> Int? {
        try await ManagerAPI.commandID(from: send(ManagerAPI.command(.object([
            "name": .string("EpisodeSearch"), "episodeIds": .array(ids.map { .number(Double($0)) }),
        ]))))
    }

    public func deleteSeries(id: Int, deleteFiles: Bool) async throws(APIError) {
        _ = try await send(Endpoint<EmptyResponse>.empty(.delete, "api/v3/series/\(id)", query: [
            URLQueryItem(name: "deleteFiles", value: deleteFiles ? "true" : "false"),
        ]))
    }

    public func lookup(term: String) async throws(APIError) -> [SeriesLookup] {
        let raw = try await send(Endpoint<JSONValue>.raw(.get, "api/v3/series/lookup", query: [URLQueryItem(name: "term", value: term)]))
        guard case let .array(items) = raw else { return [] }
        return items.compactMap { try? SeriesLookup(raw: $0) }
    }

    public func add(
        _ lookup: SeriesLookup, qualityProfileID: Int, rootFolderPath: String,
        monitor: MonitorOption, seasonFolder: Bool, searchNow: Bool
    ) async throws(APIError) -> Series {
        var body = lookup.raw
        body["qualityProfileId"] = .number(Double(qualityProfileID))
        body["rootFolderPath"] = .string(rootFolderPath)
        body["monitored"] = .bool(monitor != .none)
        body["seasonFolder"] = .bool(seasonFolder)
        body["addOptions"] = .object([
            "monitor": .string(monitor.rawValue),
            "searchForMissingEpisodes": .bool(searchNow),
            "searchForCutoffUnmetEpisodes": .bool(false),
        ])
        return try await send(.json(.post, "api/v3/series", body: body))
    }

    public func calendar(start: Date, end: Date) async throws(APIError) -> [Episode] {
        try await send(.json(.get, "api/v3/calendar", query: [
            URLQueryItem(name: "start", value: start.formatted(.iso8601)),
            URLQueryItem(name: "end", value: end.formatted(.iso8601)),
            URLQueryItem(name: "includeSeries", value: "true"),
            URLQueryItem(name: "unmonitored", value: "false"),
        ]))
    }

    public func queue() async throws(APIError) -> [SonarrQueueRecord] {
        let page: QueuePage<SonarrQueueRecord> = try await send(.json(.get, "api/v3/queue", query: [
            URLQueryItem(name: "page", value: "1"),
            URLQueryItem(name: "pageSize", value: "500"),
            URLQueryItem(name: "includeSeries", value: "true"),
            URLQueryItem(name: "includeEpisode", value: "true"),
            // Downloads the server couldn't match to a series, like the web UI shows.
            URLQueryItem(name: "includeUnknownSeriesItems", value: "true"),
        ]))
        return page.records
    }

    public func queueDetails(seriesID: Int) async throws(APIError) -> [SonarrQueueRecord] {
        try await send(.json(.get, "api/v3/queue/details", query: [
            URLQueryItem(name: "seriesId", value: String(seriesID)),
        ]))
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

    public func releases(episodeID: Int) async throws(APIError) -> [Release] {
        try await send(ManagerAPI.releases([URLQueryItem(name: "episodeId", value: String(episodeID))]))
    }

    public func releases(seriesID: Int, season: Int) async throws(APIError) -> [Release] {
        try await send(ManagerAPI.releases([
            URLQueryItem(name: "seriesId", value: String(seriesID)), URLQueryItem(name: "seasonNumber", value: String(season)),
        ]))
    }

    public func grab(_ release: Release) async throws(APIError) { _ = try await send(ManagerAPI.grab(release)) }
}

extension SonarrClient {
    /// Manual import matched against this server's series.
    public func manualImporter() -> ManagerManualImporter {
        let client = self
        return ManagerManualImporter(
            kind: .series, http: http, connection: connection,
            mediaChoices: { () async throws(APIError) -> [ImportMediaChoice] in
                try await client.series()
                    .sorted { ($0.sortTitle ?? $0.title).localizedStandardCompare($1.sortTitle ?? $1.title) == .orderedAscending }
                    .map { ImportMediaChoice(id: $0.id, title: $0.title, year: $0.year) }
            },
            episodes: { (seriesID: Int) async throws(APIError) -> [ImportEpisode] in
                try await client.episodes(seriesID: seriesID).map {
                    ImportEpisode(id: $0.id, seasonNumber: $0.seasonNumber, episodeNumber: $0.episodeNumber, title: $0.title, hasFile: $0.hasFile)
                }
            }
        )
    }
}
