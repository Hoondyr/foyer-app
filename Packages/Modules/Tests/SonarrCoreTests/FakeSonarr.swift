import Core
import Foundation
import LibraryManagerCore
@testable import SonarrCore

/// A scriptable SonarrServicing. Set `failure` to make every call throw.
actor FakeSonarr: SonarrServicing {
    var seriesList: [Series] = []
    var episodeList: [Episode] = []
    var fileList: [EpisodeFile] = []
    var failure: APIError?
    var holdMonitorCalls = false
    private var heldMonitor: CheckedContinuation<Void, Never>?
    var holdWrites = false
    private var heldWrites: [CheckedContinuation<Void, Never>] = []
    private(set) var calls: [String] = []
    var holdBulk = false
    private var heldBulk: CheckedContinuation<Void, Never>?

    func set(series: [Series]) { seriesList = series }
    func set(episodes: [Episode]) { episodeList = episodes }
    func set(files: [EpisodeFile]) { fileList = files }
    func set(failure: APIError?) { self.failure = failure }
    func set(holdMonitorCalls: Bool) { self.holdMonitorCalls = holdMonitorCalls }

    var hasHeldMonitorCall: Bool { heldMonitor != nil }
    func releaseMonitorCall() { heldMonitor?.resume(); heldMonitor = nil }

    func set(holdBulk: Bool) { self.holdBulk = holdBulk }
    var hasHeldBulk: Bool { heldBulk != nil }
    func releaseBulk() { holdBulk = false; heldBulk?.resume(); heldBulk = nil }

    func set(holdWrites: Bool) { self.holdWrites = holdWrites }
    var heldWriteCount: Int { heldWrites.count }
    /// Stops holding and lets every held season write continue.
    func releaseWrites() {
        holdWrites = false
        let held = heldWrites
        heldWrites = []
        held.forEach { $0.resume() }
    }

    private func record(_ call: String) throws(APIError) {
        calls.append(call)
        if let failure { throw failure }
    }

    func series() async throws(APIError) -> [Series] { try record("series"); return seriesList }
    func series(id: Int) async throws(APIError) -> Series {
        try record("series/\(id)")
        guard let match = seriesList.first(where: { $0.id == id }) else { throw .notFound }
        return match
    }
    func episodes(seriesID: Int) async throws(APIError) -> [Episode] { try record("episodes"); return episodeList }
    func episodeFiles(seriesID: Int) async throws(APIError) -> [EpisodeFile] { try record("files"); return fileList }

    func setSeriesMonitored(id: Int, _ monitored: Bool) async throws(APIError) {
        if holdMonitorCalls { await withCheckedContinuation { heldMonitor = $0 } }
        try record("monitor-series/\(id)/\(monitored)")
    }
    func setSeasonMonitored(seriesID: Int, season: Int, _ monitored: Bool) async throws(APIError) {
        if holdWrites { await withCheckedContinuation { heldWrites.append($0) } }
        try record("monitor-season/\(season)/\(monitored)")
    }
    func setEpisodesMonitored(ids: [Int], _ monitored: Bool) async throws(APIError) {
        try record("monitor-episodes/\(ids)/\(monitored)")
    }
    func searchSeries(id: Int) async throws(APIError) -> Int? { try record("search-series/\(id)"); return nil }
    func searchSeason(seriesID: Int, season: Int) async throws(APIError) -> Int? { try record("search-season/\(season)"); return nil }
    func searchEpisodes(ids: [Int]) async throws(APIError) -> Int? { try record("search-episodes/\(ids)"); return nil }
    func deleteSeries(id: Int, deleteFiles: Bool) async throws(APIError) { try record("delete/\(id)/\(deleteFiles)") }
    func lookup(term: String) async throws(APIError) -> [SeriesLookup] { try record("lookup"); return [] }
    func add(_ lookup: SeriesLookup, qualityProfileID: Int, rootFolderPath: String, monitor: MonitorOption, seasonFolder: Bool, searchNow: Bool) async throws(APIError) -> Series {
        try record("add"); return Series(id: 99, title: lookup.title)
    }
    func calendar(start: Date, end: Date) async throws(APIError) -> [Episode] { try record("calendar"); return [] }
    /// The id RefreshMonitoredDownloads answers with; nil means the server sent none.
    var refreshCommandID: Int?
    func set(refreshCommandID: Int?) { self.refreshCommandID = refreshCommandID }
    func refreshMonitoredDownloads() async throws(APIError) -> Int? { try record("refresh-downloads"); return refreshCommandID }
    var queueDetailsReply: [SonarrQueueRecord] = []
    /// Fails only the queue-details call, so the rest of the screen still loads.
    var queueDetailsFailure: APIError?
    func set(queueDetails: [SonarrQueueRecord]) { queueDetailsReply = queueDetails }
    func set(queueDetailsFailure: APIError?) { self.queueDetailsFailure = queueDetailsFailure }
    func queueDetails(seriesID: Int) async throws(APIError) -> [SonarrQueueRecord] {
        // Only queueDetailsFailure fails this call, so a test can fail the reload behind it.
        calls.append("queue-details")
        if let queueDetailsFailure { throw queueDetailsFailure }
        return queueDetailsReply
    }
    var queueReply: [SonarrQueueRecord] = []
    func set(queue: [SonarrQueueRecord]) { queueReply = queue }
    func queue() async throws(APIError) -> [SonarrQueueRecord] { try record("queue"); return queueReply }
    func removeQueueItem(id: Int, blocklist: Bool) async throws(APIError) { try record("remove-queue") }
    func qualityProfiles() async throws(APIError) -> [QualityProfile] { try record("profiles"); return [] }
    func rootFolders() async throws(APIError) -> [RootFolder] { try record("folders"); return [] }
    func status() async throws(APIError) -> SystemStatus { try record("status"); throw .notFound }
    func commandStatus(id: Int) async throws(APIError) -> CommandStatus { try record("command/\(id)"); return CommandStatus(id: id, state: .completed, message: nil) }
    func releases(episodeID: Int) async throws(APIError) -> [Release] { try record("releases-episode/\(episodeID)"); return [] }
    func releases(seriesID: Int, season: Int) async throws(APIError) -> [Release] { try record("releases-season/\(season)"); return [] }
    func grab(_ release: Release) async throws(APIError) { try record("grab/\(release.guid)") }
    var deleteFailure: APIError?
    func set(deleteFailure: APIError?) { self.deleteFailure = deleteFailure }
    func deleteEpisodeFiles(ids: [Int]) async throws(APIError) {
        try record("delete-files/\(ids)")
        if let deleteFailure { throw deleteFailure }
        fileList.removeAll { ids.contains($0.id) }
    }
    func updateEpisodeFiles(ids: [Int], with edit: FileEdit) async throws(APIError) {
        try record("update-files/\(ids)")
        if let deleteFailure { throw deleteFailure }
    }
    func renamePreview(seriesID: Int) async throws(APIError) -> [RenamePreview] { try record("rename-preview/\(seriesID)"); return [] }
    func renameFiles(seriesID: Int, fileIDs: [Int]) async throws(APIError) -> Int? { try record("rename/\(fileIDs)"); return nil }
    func refreshSeries(id: Int) async throws(APIError) -> Int? { try record("refresh/\(id)"); return nil }
    func updateSeries(id: Int, _ draft: SeriesEditDraft, moveFiles: Bool) async throws(APIError) { try record("update-series/\(id)/\(moveFiles)") }
    func tags() async throws(APIError) -> [MediaTag] { try record("tags"); return [] }
    func createTag(label: String) async throws(APIError) -> MediaTag { try record("create-tag/\(label)"); return MediaTag(id: 99, label: label) }
    func editSeries(ids: [Int], _ edit: SeriesBulkEdit) async throws(APIError) {
        if holdBulk { await withCheckedContinuation { heldBulk = $0 } }
        try record("edit-series/\(ids)")
    }
    func deleteSeries(ids: [Int], deleteFiles: Bool, addImportListExclusion: Bool) async throws(APIError) {
        try record("delete-series/\(ids)/\(deleteFiles)/\(addImportListExclusion)")
    }
    func qualities() async throws(APIError) -> [QualityOption] { try record("qualities"); return [] }
    func languages() async throws(APIError) -> [LanguageOption] { try record("languages"); return [] }
}

func stats(files: Int, episodes: Int, size: Int64 = 0) -> SeriesStatistics {
    SeriesStatistics(episodeFileCount: files, episodeCount: episodes, totalEpisodeCount: episodes, sizeOnDisk: size, percentOfEpisodes: 0)
}

extension FakeSonarr {
    func history(page: Int, pageSize: Int, eventTypes: [Int]) async throws(APIError) -> PagedRecords<SonarrHistoryRecord> {
        try record("history/\(page)")
        return PagedRecords(page: page, pageSize: pageSize, totalRecords: 0, records: [])
    }
    func history(seriesID: Int) async throws(APIError) -> [SonarrHistoryRecord] { try record("history/series/\(seriesID)"); return [] }
    func history(episodeID: Int) async throws(APIError) -> [SonarrHistoryRecord] { try record("history/episode/\(episodeID)"); return [] }
    func markHistoryFailed(id: Int) async throws(APIError) { try record("history/failed/\(id)") }
}

extension FakeSonarr {
    func missing(page: Int, pageSize: Int) async throws(APIError) -> PagedRecords<Episode> {
        try record("missing/\(page)")
        return PagedRecords(page: page, pageSize: pageSize, totalRecords: 0, records: [])
    }
    func searchAllMissing() async throws(APIError) -> Int? { try record("search-all-missing"); return nil }
}
