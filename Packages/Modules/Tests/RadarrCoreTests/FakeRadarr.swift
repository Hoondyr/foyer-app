import Core
import Foundation
import LibraryManagerCore
@testable import RadarrCore

actor FakeRadarr: RadarrServicing {
    var movieList: [Movie] = []
    var failure: APIError?
    var fileList: [MovieFile] = []
    var extraList: [ExtraFile] = []
    var extrasFailure: APIError?
    private(set) var calls: [String] = []
    var holdBulk = false
    private var heldBulk: CheckedContinuation<Void, Never>?

    func set(holdBulk: Bool) { self.holdBulk = holdBulk }
    var hasHeldBulk: Bool { heldBulk != nil }
    func releaseBulk() { holdBulk = false; heldBulk?.resume(); heldBulk = nil }

    func set(movies: [Movie]) { movieList = movies }
    func set(failure: APIError?) { self.failure = failure }
    func set(files: [MovieFile]) { fileList = files }
    func set(extras: [ExtraFile]) { extraList = extras }
    func set(extrasFailure: APIError?) { self.extrasFailure = extrasFailure }

    private func record(_ call: String) throws(APIError) {
        calls.append(call)
        if let failure { throw failure }
    }

    func movies() async throws(APIError) -> [Movie] { try record("movies"); return movieList }
    func movie(id: Int) async throws(APIError) -> Movie {
        try record("movie/\(id)")
        guard let match = movieList.first(where: { $0.id == id }) else { throw .notFound }
        return match
    }
    func setMovieMonitored(id: Int, _ monitored: Bool) async throws(APIError) { try record("monitor/\(id)/\(monitored)") }
    func searchMovie(id: Int) async throws(APIError) -> Int? { try record("search/\(id)"); return nil }
    func deleteMovie(id: Int, deleteFiles: Bool) async throws(APIError) { try record("delete/\(id)/\(deleteFiles)") }
    func lookup(term: String) async throws(APIError) -> [MovieLookup] { try record("lookup"); return [] }
    func add(_ lookup: MovieLookup, qualityProfileID: Int, rootFolderPath: String, monitored: Bool, minimumAvailability: MinimumAvailability, searchNow: Bool) async throws(APIError) -> Movie {
        try record("add"); return Movie(id: 99, title: lookup.title)
    }
    func calendar(start: Date, end: Date) async throws(APIError) -> [Movie] { try record("calendar"); return [] }
    /// The id RefreshMonitoredDownloads answers with; nil means the server sent none.
    var refreshCommandID: Int?
    func set(refreshCommandID: Int?) { self.refreshCommandID = refreshCommandID }
    func refreshMonitoredDownloads() async throws(APIError) -> Int? { try record("refresh-downloads"); return refreshCommandID }
    var queueDetailsReply: [RadarrQueueRecord] = []
    /// Fails only the queue-details call, so the rest of the screen still loads.
    var queueDetailsFailure: APIError?
    func set(queueDetails: [RadarrQueueRecord]) { queueDetailsReply = queueDetails }
    func set(queueDetailsFailure: APIError?) { self.queueDetailsFailure = queueDetailsFailure }
    func queueDetails(movieID: Int) async throws(APIError) -> [RadarrQueueRecord] {
        // Only queueDetailsFailure fails this call, so a test can fail the reload behind it.
        calls.append("queue-details")
        if let queueDetailsFailure { throw queueDetailsFailure }
        return queueDetailsReply
    }
    var queueReply: [RadarrQueueRecord] = []
    func set(queue: [RadarrQueueRecord]) { queueReply = queue }
    func queue() async throws(APIError) -> [RadarrQueueRecord] { try record("queue"); return queueReply }
    func removeQueueItem(id: Int, blocklist: Bool) async throws(APIError) { try record("remove") }
    func qualityProfiles() async throws(APIError) -> [QualityProfile] { try record("profiles"); return [] }
    func rootFolders() async throws(APIError) -> [RootFolder] { try record("folders"); return [] }
    func status() async throws(APIError) -> SystemStatus { try record("status"); throw .notFound }
    func commandStatus(id: Int) async throws(APIError) -> CommandStatus { try record("command/\(id)"); return CommandStatus(id: id, state: .completed, message: nil) }
    func releases(movieID: Int) async throws(APIError) -> [Release] { try record("releases/\(movieID)"); return [] }
    func grab(_ release: Release) async throws(APIError) { try record("grab/\(release.guid)") }
    func movieFiles(movieID: Int) async throws(APIError) -> [MovieFile] { try record("files/\(movieID)"); return fileList }
    func extraFiles(movieID: Int) async throws(APIError) -> [ExtraFile] {
        try record("extras/\(movieID)")
        if let extrasFailure { throw extrasFailure }
        return extraList
    }
    func deleteMovieFiles(ids: [Int]) async throws(APIError) {
        try record("delete-files/\(ids)")
        fileList.removeAll { ids.contains($0.id) }
    }
    var updateFailure: APIError?
    func set(updateFailure: APIError?) { self.updateFailure = updateFailure }
    func updateMovieFiles(ids: [Int], with edit: FileEdit) async throws(APIError) {
        try record("update-files/\(ids)")
        if let updateFailure { throw updateFailure }
    }
    func renamePreview(movieID: Int) async throws(APIError) -> [RenamePreview] { try record("rename-preview/\(movieID)"); return [] }
    func renameFiles(movieID: Int, fileIDs: [Int]) async throws(APIError) -> Int? { try record("rename/\(fileIDs)"); return nil }
    func refreshMovie(id: Int) async throws(APIError) -> Int? { try record("refresh/\(id)"); return nil }
    func updateMovie(id: Int, _ draft: MovieEditDraft, moveFiles: Bool) async throws(APIError) { try record("update-movie/\(id)/\(moveFiles)") }
    func tags() async throws(APIError) -> [MediaTag] { try record("tags"); return [] }
    func createTag(label: String) async throws(APIError) -> MediaTag { try record("create-tag/\(label)"); return MediaTag(id: 99, label: label) }
    func editMovies(ids: [Int], _ edit: MovieBulkEdit) async throws(APIError) {
        if holdBulk { await withCheckedContinuation { heldBulk = $0 } }
        try record("edit-movies/\(ids)")
    }
    func deleteMovies(ids: [Int], deleteFiles: Bool, addImportExclusion: Bool) async throws(APIError) {
        try record("delete-movies/\(ids)/\(deleteFiles)/\(addImportExclusion)")
    }
    func qualities() async throws(APIError) -> [QualityOption] { try record("qualities"); return [] }
    func languages() async throws(APIError) -> [LanguageOption] { try record("languages"); return [] }
}

extension FakeRadarr {
    func history(page: Int, pageSize: Int, eventTypes: [Int]) async throws(APIError) -> PagedRecords<RadarrHistoryRecord> {
        try record("history/\(page)")
        return PagedRecords(page: page, pageSize: pageSize, totalRecords: 0, records: [])
    }
    func history(movieID: Int) async throws(APIError) -> [RadarrHistoryRecord] { try record("history/movie/\(movieID)"); return [] }
    func markHistoryFailed(id: Int) async throws(APIError) { try record("history/failed/\(id)") }
}

extension FakeRadarr {
    func missing(page: Int, pageSize: Int) async throws(APIError) -> PagedRecords<Movie> {
        try record("missing/\(page)")
        return PagedRecords(page: page, pageSize: pageSize, totalRecords: 0, records: [])
    }
    func searchAllMissing() async throws(APIError) -> Int? { try record("search-all-missing"); return nil }
}
