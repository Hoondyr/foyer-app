import Core
import Foundation
@testable import SeerrCore

let serverA = ServerTag(id: UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!, name: "A")
let serverB = ServerTag(id: UUID(uuidString: "00000000-0000-0000-0000-00000000000B")!, name: "B")
let baseA = URL(string: "https://a.test/")!

func date(_ minutes: Int) -> Date { Date(timeIntervalSince1970: 1_800_000_000 + Double(minutes) * 60) }

func movieRequest(_ id: Int, tmdb: Int? = nil, status: SeerrRequestStatus = .pending, at minutes: Int) -> SeerrRequest {
    SeerrRequest(
        id: id, status: status, type: .movie, createdAt: date(minutes), updatedAt: date(minutes),
        requestedBy: SeerrUser(id: 3, displayName: "Alex"),
        media: SeerrMediaInfo(id: id, mediaType: .movie, tmdbId: tmdb ?? id * 100, status: .pending)
    )
}

func movie(_ tmdb: Int, _ name: String) -> SeerrTitle {
    SeerrTitle(id: SeerrTitleID(type: .movie, tmdbId: tmdb), name: name)
}

/// A scriptable SeerrServicing. Calls can fail, and searches and request lists can be held open.
actor FakeSeerr: SeerrServicing {
    var requestList: [SeerrRequest] = []
    var pendingCount = 0
    var titles: [SeerrTitleID: SeerrTitle] = [:]
    var trendingPages: [Int: SeerrPage<SeerrTitle>] = [:]
    var searchPages: [String: SeerrPage<SeerrTitle>] = [:]
    var arr: [SeerrArrServer] = []
    var failure: APIError?
    var writeFailure: APIError?
    var titleFailure: APIError?
    var cachesImagesValue = true
    var ratingsValue = SeerrRatings()
    var holdSearches = false
    var holdRequests = false
    private var held: [CheckedContinuation<Void, Never>] = []
    private(set) var calls: [String] = []
    private(set) var sentRequests: [SeerrNewRequest] = []

    func set(requests: [SeerrRequest], pending: Int? = nil) {
        requestList = requests
        pendingCount = pending ?? requests.filter { $0.status == .pending }.count
    }

    func set(titles: [SeerrTitle]) { for title in titles { self.titles[title.id] = title } }
    func set(trending page: Int, _ value: SeerrPage<SeerrTitle>) { trendingPages[page] = value }
    func set(search query: String, _ value: SeerrPage<SeerrTitle>) { searchPages[query] = value }
    func set(arr: [SeerrArrServer]) { self.arr = arr }
    func set(failure: APIError?) { self.failure = failure }
    func set(writeFailure: APIError?) { self.writeFailure = writeFailure }
    func set(titleFailure: APIError?) { self.titleFailure = titleFailure }
    func set(cachesImages: Bool) { cachesImagesValue = cachesImages }
    func set(ratings: SeerrRatings) { ratingsValue = ratings }
    func set(holdSearches: Bool) { self.holdSearches = holdSearches }
    func set(holdRequests: Bool) { self.holdRequests = holdRequests }
    var heldCount: Int { held.count }

    /// Lets the held calls go, newest first when `reversed`.
    func releaseHeld(reversed: Bool = false) {
        holdSearches = false
        holdRequests = false
        let waiting = reversed ? held.reversed() : held
        held = []
        for continuation in waiting { continuation.resume() }
    }

    /// Lets only the newest held call go.
    func releaseNewest() {
        guard let last = held.popLast() else { return }
        last.resume()
    }

    private func hold() async {
        await withCheckedContinuation { held.append($0) }
    }

    func status(checkUpdate: Bool) async throws(APIError) -> SeerrServerStatus {
        calls.append("status")
        if let failure { throw failure }
        return SeerrServerStatus(version: "3.5.2", updateAvailable: true)
    }

    func cachesImages() async throws(APIError) -> Bool {
        calls.append("cachesImages")
        return cachesImagesValue
    }

    func requests(filter: SeerrRequestFilter, sort: SeerrRequestSort, skip: Int, take: Int) async throws(APIError) -> SeerrPage<SeerrRequest> {
        calls.append("requests \(filter.rawValue) \(skip)")
        if holdRequests { await hold() }
        if let failure { throw failure }
        let matching = requestList.filter { filter == .all || (filter == .pending && $0.status == .pending) || (filter == .approved && $0.status == .approved) || filter == .failed && $0.status == .failed }
        let sorted = matching.sorted { (sort == .modified ? $0.updatedAt : $0.createdAt) ?? .distantPast > (sort == .modified ? $1.updatedAt : $1.createdAt) ?? .distantPast }
        let slice = Array(sorted.dropFirst(skip).prefix(take))
        let pages = max(1, Int((Double(sorted.count) / Double(take)).rounded(.up)))
        return SeerrPage(page: skip / take + 1, pages: pages, total: sorted.count, results: slice)
    }

    func requestCount() async throws(APIError) -> SeerrRequestCount {
        calls.append("count")
        if let failure { throw failure }
        return SeerrRequestCount(pending: pendingCount)
    }

    private func update(_ id: Int, to status: SeerrRequestStatus) throws(APIError) -> SeerrRequest {
        if let writeFailure { throw writeFailure }
        guard let index = requestList.firstIndex(where: { $0.id == id }) else { throw .notFound }
        let old = requestList[index]
        let new = SeerrRequest(id: id, status: status, type: old.type, is4k: old.is4k, createdAt: old.createdAt, updatedAt: old.updatedAt,
                               requestedBy: old.requestedBy, seasons: old.seasons, media: old.media)
        requestList[index] = new
        if old.status == .pending { pendingCount -= 1 }
        return new
    }

    func approve(_ id: Int) async throws(APIError) -> SeerrRequest {
        calls.append("approve \(id)")
        return try update(id, to: .approved)
    }

    func decline(_ id: Int) async throws(APIError) -> SeerrRequest {
        calls.append("decline \(id)")
        return try update(id, to: .declined)
    }

    func retry(_ id: Int) async throws(APIError) -> SeerrRequest {
        calls.append("retry \(id)")
        return try update(id, to: .approved)
    }

    func deleteRequest(_ id: Int) async throws(APIError) {
        calls.append("delete \(id)")
        if let writeFailure { throw writeFailure }
        requestList.removeAll { $0.id == id }
    }

    func title(_ id: SeerrTitleID) async throws(APIError) -> SeerrTitle {
        calls.append("title \(id.tmdbId)")
        if let titleFailure { throw titleFailure }
        guard let title = titles[id] else { throw .notFound }
        return title
    }

    func ratings(_ id: SeerrTitleID) async throws(APIError) -> SeerrRatings {
        calls.append("ratings \(id.tmdbId)")
        return ratingsValue
    }

    func trending(page: Int, type: SeerrMediaType?) async throws(APIError) -> SeerrPage<SeerrTitle> {
        calls.append("trending \(page) \(type?.rawValue ?? "all")")
        if let failure { throw failure }
        let value = trendingPages[page] ?? SeerrPage(page: page, pages: page, total: 0, results: [])
        guard let type else { return value }
        return SeerrPage(page: value.page, pages: value.pages, total: value.total, results: value.results.filter { $0.id.type == type })
    }

    func search(_ query: String, page: Int) async throws(APIError) -> SeerrPage<SeerrTitle> {
        calls.append("search \(query)")
        if holdSearches { await hold() }
        if let failure { throw failure }
        return searchPages[query] ?? SeerrPage(page: 1, pages: 1, total: 0, results: [])
    }

    func arrServers(_ type: SeerrMediaType) async throws(APIError) -> [SeerrArrServer] {
        calls.append("arrServers")
        return arr
    }

    func arrOptions(_ type: SeerrMediaType, serverID: Int) async throws(APIError) -> SeerrArrOptions { SeerrArrOptions() }

    func arrAddresses(_ type: SeerrMediaType) async throws(APIError) -> [SeerrArrAddress] { [] }

    func request(_ new: SeerrNewRequest) async throws(APIError) -> SeerrRequest {
        calls.append("request \(new.tmdbId)")
        if let writeFailure { throw writeFailure }
        sentRequests.append(new)
        return SeerrRequest(id: 99, status: .approved, type: new.type)
    }
}
