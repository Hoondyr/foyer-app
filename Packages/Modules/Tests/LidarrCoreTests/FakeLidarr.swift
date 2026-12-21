import Core
import Foundation
import LibraryManagerCore
@testable import LidarrCore

let mainServer = ServerTag(id: UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!, name: "Lidarr")
let otherServer = ServerTag(id: UUID(uuidString: "00000000-0000-0000-0000-00000000000B")!, name: "Lidarr Lossless")

/// An item id on a server; the main one unless another is named.
func sid(_ item: Int, on server: ServerTag = mainServer) -> ServedID {
    ServedID(server: server.id, item: item)
}

/// A scriptable LidarrServicing. Set `failure` to make every call throw.
actor FakeLidarr: LidarrServicing {
    var artistList: [Artist] = []
    var albumList: [Album] = []
    var trackList: [Track] = []
    var metadataList: [MetadataProfile] = [MetadataProfile(id: 1, name: "Standard")]
    var fileList: [MediaFile] = []
    var missingList: [Album] = []
    var failure: APIError?
    /// Only writes fail; reads still answer.
    var writeFailure: APIError?
    var holdWrites = false
    private var heldWrites: [CheckedContinuation<Void, Never>] = []
    private(set) var calls: [String] = []

    func set(artists: [Artist]) { artistList = artists }
    func set(albums: [Album]) { albumList = albums }
    func set(tracks: [Track]) { trackList = tracks }
    func set(metadata: [MetadataProfile]) { metadataList = metadata }
    func set(files: [MediaFile]) { fileList = files }
    func set(missing: [Album]) { missingList = missing }
    func set(failure: APIError?) { self.failure = failure }
    func set(writeFailure: APIError?) { self.writeFailure = writeFailure }
    func set(holdWrites: Bool) { self.holdWrites = holdWrites }
    var heldWriteCount: Int { heldWrites.count }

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

    private func write(_ call: String) async throws(APIError) {
        if holdWrites { await withCheckedContinuation { heldWrites.append($0) } }
        try record(call)
        if let writeFailure { throw writeFailure }
    }

    func artists() async throws(APIError) -> [Artist] { try record("artists"); return artistList }
    func artist(id: Int) async throws(APIError) -> Artist {
        try record("artist/\(id)")
        guard let match = artistList.first(where: { $0.id == id }) else { throw .notFound }
        return match
    }
    func albums(artistID: Int) async throws(APIError) -> [Album] { try record("albums/\(artistID)"); return albumList }
    func album(id: Int) async throws(APIError) -> Album {
        try record("album/\(id)")
        guard let match = albumList.first(where: { $0.id == id }) else { throw .notFound }
        return match
    }
    func tracks(albumID: Int) async throws(APIError) -> [Track] { try record("tracks/\(albumID)"); return trackList }
    func setArtistMonitored(id: Int, _ monitored: Bool) async throws(APIError) { try await write("monitor-artist/\(id)/\(monitored)") }
    func setAlbumsMonitored(ids: [Int], _ monitored: Bool) async throws(APIError) {
        try await write("monitor-albums/\(ids.map(String.init).joined(separator: ","))/\(monitored)")
    }
    func searchArtist(id: Int) async throws(APIError) -> Int? { try record("search-artist/\(id)"); return 1 }
    func searchAlbums(ids: [Int]) async throws(APIError) -> Int? { try record("search-albums/\(ids.map(String.init).joined(separator: ","))"); return 2 }
    func refreshArtist(id: Int) async throws(APIError) -> Int? { try record("refresh-artist/\(id)"); return 3 }
    func deleteArtist(id: Int, deleteFiles: Bool, addImportListExclusion: Bool) async throws(APIError) {
        try await write("delete-artist/\(id)/\(deleteFiles)/\(addImportListExclusion)")
    }
    func updateArtist(id: Int, _ draft: ArtistEditDraft, moveFiles: Bool) async throws(APIError) { try await write("update-artist/\(id)/\(moveFiles)") }
    func lookup(term: String) async throws(APIError) -> [ArtistLookup] { try record("lookup/\(term)"); return [] }
    func add(_ lookup: ArtistLookup, options: ArtistAddOptions) async throws(APIError) -> Artist {
        try record("add/\(lookup.artistName)")
        return Artist(id: 99, artistName: lookup.artistName)
    }
    func qualityProfiles() async throws(APIError) -> [QualityProfile] { try record("qualityprofiles"); return [QualityProfile(id: 2, name: "Lossless")] }
    func metadataProfiles() async throws(APIError) -> [MetadataProfile] { try record("metadataprofiles"); return metadataList }
    func rootFolders() async throws(APIError) -> [RootFolder] {
        try record("rootfolders")
        return [RootFolder(id: 1, path: "/music", freeSpace: nil, accessible: true)]
    }
    func status() async throws(APIError) -> SystemStatus { throw .notFound }
    func commandStatus(id: Int) async throws(APIError) -> CommandStatus { throw .notFound }
    func calendar(start: Date, end: Date) async throws(APIError) -> [Album] { try record("calendar"); return [] }
    /// The id RefreshMonitoredDownloads answers with; nil means the server sent none.
    var refreshCommandID: Int?
    func set(refreshCommandID: Int?) { self.refreshCommandID = refreshCommandID }
    func refreshMonitoredDownloads() async throws(APIError) -> Int? { try record("refresh-downloads"); return refreshCommandID }
    var queueDetailsReply: [LidarrQueueRecord] = []
    /// Fails only the queue-details call, so the rest of the screen still loads.
    var queueDetailsFailure: APIError?
    func set(queueDetails: [LidarrQueueRecord]) { queueDetailsReply = queueDetails }
    func set(queueDetailsFailure: APIError?) { self.queueDetailsFailure = queueDetailsFailure }
    func queueDetails(artistID: Int) async throws(APIError) -> [LidarrQueueRecord] {
        // Only queueDetailsFailure fails this call, so a test can fail the reload behind it.
        calls.append("queue-details")
        if let queueDetailsFailure { throw queueDetailsFailure }
        return queueDetailsReply
    }
    var queueReply: [LidarrQueueRecord] = []
    func set(queue: [LidarrQueueRecord]) { queueReply = queue }
    func queue() async throws(APIError) -> [LidarrQueueRecord] { try record("queue"); return queueReply }
    func removeQueueItem(id: Int, blocklist: Bool) async throws(APIError) { try await write("remove-queue/\(id)") }
    func history(page: Int, pageSize: Int, eventTypes: [Int]) async throws(APIError) -> PagedRecords<LidarrHistoryRecord> {
        try record("history/\(page)")
        return PagedRecords(page: page, pageSize: pageSize, totalRecords: 0, records: [])
    }
    func history(artistID: Int, albumID: Int?) async throws(APIError) -> [LidarrHistoryRecord] { try record("history-artist/\(artistID)"); return [] }
    func markHistoryFailed(id: Int) async throws(APIError) { try await write("mark-failed/\(id)") }
    func tags() async throws(APIError) -> [MediaTag] { try record("tags"); return [] }
    func createTag(label: String) async throws(APIError) -> MediaTag { try record("create-tag/\(label)"); return MediaTag(id: 1, label: label) }

    func qualities() async throws(APIError) -> [QualityOption] { try record("qualities"); return [] }
    func languages() async throws(APIError) -> [LanguageOption] { [] }
    func trackFiles(artistID: Int) async throws(APIError) -> [MediaFile] { try record("files-artist/\(artistID)"); return fileList }
    func trackFiles(albumID: Int) async throws(APIError) -> [MediaFile] { try record("files-album/\(albumID)"); return fileList }
    func updateTrackFiles(_ files: [MediaFile], _ edit: FileEdit) async throws(APIError) {
        try await write("update-files/\(files.map { String($0.id) }.joined(separator: ","))")
    }
    func deleteTrackFiles(ids: [Int]) async throws(APIError) {
        try await write("delete-files/\(ids.map(String.init).joined(separator: ","))")
        fileList.removeAll { ids.contains($0.id) }
    }
    func renamePreviews(artistID: Int) async throws(APIError) -> [RenamePreview] { try record("rename-preview/\(artistID)"); return [] }
    func renameFiles(artistID: Int, fileIDs: [Int]) async throws(APIError) -> Int? { try record("rename/\(artistID)"); return 4 }
    func refreshAlbum(id: Int) async throws(APIError) -> Int? { try record("refresh-album/\(id)"); return 5 }
    func releases(albumID: Int) async throws(APIError) -> [Release] { try record("releases/\(albumID)"); return [] }
    func grab(_ release: Release) async throws(APIError) { try await write("grab/\(release.guid)") }
    func missing(page: Int, pageSize: Int) async throws(APIError) -> PagedRecords<Album> {
        try record("missing/\(page)")
        let start = (page - 1) * pageSize
        let slice = start < missingList.count ? Array(missingList[start..<min(start + pageSize, missingList.count)]) : []
        return PagedRecords(page: page, pageSize: pageSize, totalRecords: missingList.count, records: slice)
    }
    func searchAllMissing() async throws(APIError) -> Int? { try record("search-missing"); return 6 }
    func bulkEdit(ids: [Int], _ edit: ArtistBulkEdit) async throws(APIError) { try await write("bulk-edit/\(ids.map(String.init).joined(separator: ","))") }
    func bulkDelete(ids: [Int], deleteFiles: Bool, addImportListExclusion: Bool) async throws(APIError) {
        try await write("bulk-delete/\(ids.map(String.init).joined(separator: ","))/\(deleteFiles)/\(addImportListExclusion)")
    }
}

extension ArtistLibraryModel {
    /// A library with only the one server, as most tests need.
    convenience init(client: any LidarrServicing) {
        self.init(servers: [ServerClient(tag: mainServer, client: client)])
    }
}

extension Loadable {
    /// The error of a failed state, for tests.
    var error: APIError? {
        if case let .failed(error, _) = self { return error }
        return nil
    }
}
