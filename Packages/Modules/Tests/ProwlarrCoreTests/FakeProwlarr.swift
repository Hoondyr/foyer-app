import Core
import Foundation
import LibraryManagerCore
@testable import ProwlarrCore

let mainServer = ServerTag(id: UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!, name: "A")
let otherServer = ServerTag(id: UUID(uuidString: "00000000-0000-0000-0000-00000000000B")!, name: "B")

func sid(_ item: Int, on server: ServerTag = mainServer) -> ServedID { ServedID(server: server.id, item: item) }

let fixedNow = Date(timeIntervalSince1970: 1_800_000_000)

/// A scriptable ProwlarrServicing. Searches can be held open to test races.
actor FakeProwlarr: ProwlarrServicing {
    var indexerList: [ProwlarrIndexer] = []
    var statusList: [IndexerStatus] = []
    var releases: [String: [ProwlarrRelease]] = [:]
    var testResults: [IndexerTestResult] = []
    var failure: APIError?
    var writeFailure: APIError?
    var holdSearches = false
    private var held: [CheckedContinuation<Void, Never>] = []
    private(set) var calls: [String] = []

    func set(indexers: [ProwlarrIndexer], statuses: [IndexerStatus] = []) {
        indexerList = indexers
        statusList = statuses
    }

    func set(releases: [ProwlarrRelease], for query: String) { self.releases[query] = releases }
    func set(testResults: [IndexerTestResult]) { self.testResults = testResults }
    func set(failure: APIError?) { self.failure = failure }
    func set(writeFailure: APIError?) { self.writeFailure = writeFailure }
    func set(holdSearches: Bool) { self.holdSearches = holdSearches }
    var heldCount: Int { held.count }

    func releaseHeld() {
        holdSearches = false
        let waiting = held
        held = []
        waiting.forEach { $0.resume() }
    }

    private func record(_ call: String) throws(APIError) {
        calls.append(call)
        if let failure { throw failure }
    }

    private func write(_ call: String) throws(APIError) {
        try record(call)
        if let writeFailure { throw writeFailure }
    }

    func status() async throws(APIError) -> SystemStatus {
        try record("status")
        return try! JSONDecoder().decode(SystemStatus.self, from: Data(#"{"version":"2.0"}"#.utf8))
    }

    func indexers() async throws(APIError) -> [ProwlarrIndexer] {
        try record("indexers")
        return indexerList
    }

    func indexerStatuses() async throws(APIError) -> [IndexerStatus] {
        try record("statuses")
        return statusList
    }

    func setIndexerEnabled(id: Int, _ on: Bool) async throws(APIError) {
        try write("enable \(id) \(on)")
        if let index = indexerList.firstIndex(where: { $0.id == id }) { indexerList[index].enable = on }
    }

    func testIndexer(id: Int) async throws(APIError) { try write("test \(id)") }

    func testAllIndexers() async throws(APIError) -> [IndexerTestResult] {
        try write("testAll")
        return testResults
    }

    func deleteIndexer(id: Int) async throws(APIError) {
        try write("delete \(id)")
        indexerList.removeAll { $0.id == id }
    }

    func search(query: String, categories: [Int], indexerIDs: [Int]) async throws(APIError) -> [ProwlarrRelease] {
        try record("search \(query) \(categories) \(indexerIDs)")
        if holdSearches { await withCheckedContinuation { held.append($0) } }
        if Task.isCancelled { throw .cancelled }
        return releases[query] ?? []
    }

    func grab(_ release: ProwlarrRelease) async throws(APIError) { try write("grab \(release.id)") }

    func history(page: Int, pageSize: Int, event: ProwlarrHistoryEvent?) async throws(APIError) -> PagedRecords<ProwlarrHistoryRecord> {
        try record("history \(page)")
        return PagedRecords(page: page, pageSize: pageSize, totalRecords: 0, records: [])
    }

    func indexerHistory(indexerID: Int, limit: Int) async throws(APIError) -> [ProwlarrHistoryRecord] {
        try record("indexerHistory \(indexerID)")
        return []
    }

    func stats() async throws(APIError) -> IndexerStats {
        try record("stats")
        return try! JSONDecoder().decode(IndexerStats.self, from: Data("{}".utf8))
    }

    func applications() async throws(APIError) -> [ProwlarrApp] {
        try record("apps")
        return []
    }

    func syncAppIndexers() async throws(APIError) -> Int? {
        try write("sync")
        return 1
    }

    func commandStatus(id: Int) async throws(APIError) -> CommandStatus {
        try record("command \(id)")
        return CommandStatus(id: id, state: .completed, message: nil)
    }
}

func indexer(_ id: Int, _ name: String, enable: Bool = true, priority: Int = 25, protocol kind: ReleaseProtocol = .torrent) -> ProwlarrIndexer {
    ProwlarrIndexer(id: id, name: name, enable: enable, protocol: kind, priority: priority)
}

func release(_ guid: String, indexer: Int = 1, title: String, seeders: Int? = nil, size: Int64 = 0, grabs: Int? = nil) -> ProwlarrRelease {
    ProwlarrRelease(guid: guid, indexerId: indexer, indexer: "Indexer \(indexer)", title: title, size: size, grabs: grabs, seeders: seeders)
}
