import Core
import Foundation
import Testing
@testable import LibraryManagerCore

struct Row: Identifiable, Sendable, Hashable { let id: Int }

/// Serves scripted pages to a `MissingList`, with a failure switch and a page that can be held.
actor MissingScript {
    var pages: [Int: PagedRecords<Row>] = [:]
    var failure: APIError?
    var holdPage: Int?
    private var held: CheckedContinuation<Void, Never>?
    private(set) var asked: [Int] = []

    init(_ pages: [Int: PagedRecords<Row>]) { self.pages = pages }
    func set(pages: [Int: PagedRecords<Row>]) { self.pages = pages }
    func set(failure: APIError?) { self.failure = failure }
    func set(holdPage: Int?) { self.holdPage = holdPage }
    var isHolding: Bool { held != nil }
    func release() { held?.resume(); held = nil; holdPage = nil }

    func page(_ number: Int, _ size: Int) async throws(APIError) -> PagedRecords<Row> {
        asked.append(number)
        if holdPage == number { await withCheckedContinuation { held = $0 } }
        if let failure { throw failure }
        return pages[number] ?? PagedRecords(page: number, pageSize: size, totalRecords: 0, records: [])
    }
}

let missingServer = ServerTag(id: UUID(uuidString: "00000000-0000-0000-0000-0000000000AA")!, name: "Server")

func rows(_ ids: [Int], total: Int, page: Int = 1) -> PagedRecords<Row> {
    PagedRecords(page: page, pageSize: 2, totalRecords: total, records: ids.map(Row.init))
}

func waitFor(_ condition: @Sendable () async -> Bool) async {
    for _ in 0..<200 {
        if await condition() { return }
        try? await Task.sleep(for: .milliseconds(5))
    }
}

@MainActor
@Suite struct MissingListTests {
    func list(_ script: MissingScript) -> MissingList<Row> {
        MissingList(servers: [missingServer], pageSize: 2, order: { $0.id < $1.id }) { (_: UUID, page: Int, size: Int) async throws(APIError) -> PagedRecords<Row> in
            try await script.page(page, size)
        }
    }

    func fivePages() -> MissingScript {
        MissingScript([1: rows([1, 2], total: 5), 2: rows([3, 4], total: 5, page: 2), 3: rows([5], total: 5, page: 3)])
    }

    @Test func reloadLoadsFirstPage() async {
        let missing = list(fivePages())
        await missing.reload()
        #expect(missing.state.value?.map(\.item.id) == [1, 2])
        #expect(missing.totalRecords == 5)
        #expect(missing.hasMore)
    }

    @Test func loadMoreAppendsNextPage() async {
        let script = fivePages()
        let missing = list(script)
        await missing.reload()
        await missing.loadMore()
        #expect(await script.asked == [1, 2])
        #expect(missing.state.value?.map(\.item.id) == [1, 2, 3, 4])
        #expect(missing.pageLoads == 1)
    }

    @Test func loadMoreFailureOnOneServerSaysJustThat() async {
        let script = fivePages()
        let missing = list(script)
        await missing.reload()
        await script.set(failure: .unreachable("down"))
        await missing.loadMore()
        #expect(missing.loadMoreTitle == "Couldn't load more")
    }

    @Test func loadMoreSkipsDuplicates() async {
        let script = MissingScript([1: rows([1, 2], total: 5), 2: rows([2, 3], total: 5, page: 2)])
        let missing = list(script)
        await missing.reload()
        await missing.loadMore()
        #expect(missing.state.value?.map(\.item.id) == [1, 2, 3])
    }

    @Test func emptyPageEndsPaging() async {
        let script = MissingScript([1: rows([1, 2], total: 9)])
        let missing = list(script)
        await missing.reload()
        await missing.loadMore()
        #expect(!missing.hasMore)
    }

    @Test func allLoadedHasNoMore() async {
        let missing = list(MissingScript([1: rows([1, 2], total: 2)]))
        await missing.reload()
        #expect(!missing.hasMore)
    }

    @Test func failedLoadMoreKeepsRows() async {
        let script = fivePages()
        let missing = list(script)
        await missing.reload()
        await script.set(failure: .unauthorized)
        await missing.loadMore()
        #expect(missing.state.value?.map(\.item.id) == [1, 2])
        #expect(missing.loadMoreError == .unauthorized)
        #expect(missing.hasMore)
        #expect(!missing.isLoadingMore)
    }

    @Test func failedReloadKeepsPrevious() async {
        let script = fivePages()
        let missing = list(script)
        await missing.reload()
        await script.set(failure: .notFound)
        await missing.reload()
        guard case let .failed(error, previous) = missing.state else {
            Issue.record("expected failed")
            return
        }
        #expect(error == .notFound)
        #expect(previous?.map(\.item.id) == [1, 2])
    }

    @Test func cancelledReloadRestores() async {
        let script = fivePages()
        await script.set(failure: .cancelled)
        let missing = list(script)
        await missing.reload()
        guard case .idle = missing.state else {
            Issue.record("expected idle, got \(missing.state)")
            return
        }
    }

    @Test func staleLoadMoreIsDropped() async {
        let script = fivePages()
        let missing = list(script)
        await missing.reload()
        await script.set(holdPage: 2)
        let paging = Task { await missing.loadMore() }
        await waitFor { await script.isHolding }
        await script.set(pages: [1: rows([9], total: 1)])
        let reloading = Task { await missing.reload() }
        await waitFor { await script.asked.count == 3 }
        await script.release()
        await paging.value
        await reloading.value
        #expect(missing.state.value?.map(\.item.id) == [9])
        #expect(!missing.isLoadingMore)
    }

    @Test func noLoadMoreDuringReload() async {
        let script = fivePages()
        let missing = list(script)
        await missing.reload()
        await script.set(holdPage: 1)
        let reloading = Task { await missing.reload() }
        await waitFor { await script.isHolding }
        await missing.loadMore()
        await script.release()
        await reloading.value
        #expect(await script.asked == [1, 1])
    }

    @Test func removeOnlyAfterSuccess() async {
        let missing = list(fivePages())
        await missing.reload()
        await #expect(throws: APIError.notFound) {
            try await missing.unmonitor(ServedID(server: missingServer.id, item: 1)) { () async throws(APIError) in throw .notFound }
        }
        #expect(missing.state.value?.map(\.item.id) == [1, 2])
        #expect(missing.totalRecords == 5)
        try? await missing.unmonitor(ServedID(server: missingServer.id, item: 1)) { () async throws(APIError) in }
        #expect(missing.state.value?.map(\.item.id) == [2])
        #expect(missing.totalRecords == 4)
    }

    /// Unmonitoring row 2 moves every later record up one place on the server, so record 5
    /// slides from page 3 onto page 2. The next load fetches page 2 again so 5 isn't skipped.
    @Test func loadMoreAfterUnmonitorRefetchesShiftedPage() async {
        let script = MissingScript([1: rows([1, 2], total: 6), 2: rows([3, 4], total: 6, page: 2)])
        let missing = list(script)
        await missing.reload()
        await missing.loadMore()
        try? await missing.unmonitor(ServedID(server: missingServer.id, item: 2)) { () async throws(APIError) in }
        await script.set(pages: [1: rows([1, 3], total: 5), 2: rows([4, 5], total: 5, page: 2), 3: rows([6], total: 5, page: 3)])
        await missing.loadMore()
        #expect(await script.asked == [1, 2, 2])
        #expect(missing.state.value?.map(\.item.id) == [1, 3, 4, 5])
        await missing.loadMore()
        #expect(missing.state.value?.map(\.item.id) == [1, 3, 4, 5, 6])
        #expect(!missing.hasMore)
    }

    @Test func cancelledLoadMoreIsNotAFinishedPage() async {
        let script = fivePages()
        let missing = list(script)
        await missing.reload()
        await script.set(failure: .cancelled)
        await missing.loadMore()
        #expect(missing.pageLoads == 0)
    }
}

/// Missing from two ticked servers.
@MainActor
@Suite struct MissingListMultiServerTests {
    let a = ServerTag(id: UUID(uuidString: "00000000-0000-0000-0000-0000000000A1")!, name: "A")
    let b = ServerTag(id: UUID(uuidString: "00000000-0000-0000-0000-0000000000B1")!, name: "B")

    func list(_ scripts: [UUID: MissingScript]) -> MissingList<Row> {
        MissingList(servers: [a, b], pageSize: 2, order: { $0.id < $1.id }) { (server: UUID, page: Int, size: Int) async throws(APIError) -> PagedRecords<Row> in
            try await scripts[server]!.page(page, size)
        }
    }

    @Test func reloadMergesBothServers() async {
        let missing = list([
            a.id: MissingScript([1: rows([1, 4], total: 2)]),
            b.id: MissingScript([1: rows([2, 3], total: 2)]),
        ])
        await missing.reload()
        #expect(missing.state.value?.map(\.item.id) == [1, 2, 3, 4])
        #expect(missing.totalRecords == 4)
        #expect(!missing.hasMore)
    }

    @Test func oneServerFailingShowsTheOther() async {
        let failing = MissingScript([:])
        await failing.set(failure: .unreachable("down"))
        let missing = list([a.id: MissingScript([1: rows([1], total: 1)]), b.id: failing])
        await missing.reload()
        #expect(missing.state.value?.map(\.item.id) == [1])
        #expect(missing.failures == [ServerFailure(server: b, error: .unreachable("down"))])
    }

    @Test func everyServerFailingClearsTheOldBanner() async {
        let flaky = MissingScript([1: rows([1], total: 1)])
        let failing = MissingScript([:])
        await failing.set(failure: .unreachable("down"))
        let missing = list([a.id: flaky, b.id: failing])
        await missing.reload()
        #expect(missing.failures.count == 1)
        await flaky.set(failure: .unreachable("down"))
        await missing.reload()
        #expect(missing.failures.isEmpty)
    }

    @Test func loadMoreFailureNamesTheServer() async {
        let first = MissingScript([1: rows([1, 2], total: 4)])
        let second = MissingScript([1: rows([3, 4], total: 4), 2: rows([7, 8], total: 4, page: 2)])
        let missing = list([a.id: first, b.id: second])
        await missing.reload()
        await first.set(failure: .unreachable("down"))
        await missing.loadMore()
        #expect(missing.loadMoreServer == a)
        #expect(missing.loadMoreTitle == "Couldn't load more from A")
    }

    @Test func loadMoreAsksOnlyTheServerHoldingTheCutoff() async {
        let first = MissingScript([1: rows([1, 2], total: 4), 2: rows([5, 6], total: 4, page: 2)])
        let second = MissingScript([1: rows([3, 4], total: 4), 2: rows([7, 8], total: 4, page: 2)])
        let missing = list([a.id: first, b.id: second])
        await missing.reload()
        #expect(missing.state.value?.map(\.item.id) == [1, 2])
        await missing.loadMore()
        #expect(await first.asked == [1, 2])
        #expect(await second.asked == [1])
        #expect(missing.state.value?.map(\.item.id) == [1, 2, 3, 4])
    }
}
