import Core
import Foundation
import Testing
@testable import BazarrCore

struct Row: Identifiable, Sendable, Equatable { let id: Int }

/// Serves numbered rows, records each (start, length) asked, and can hold one start open.
actor WantedScript {
    var total: Int
    var failure: APIError?
    var holdStart: Int?
    private var held: CheckedContinuation<Void, Never>?
    private(set) var asked: [Int] = []
    var offset = 0

    init(total: Int) { self.total = total }

    func set(failure: APIError?) { self.failure = failure }
    func set(holdStart: Int?) { self.holdStart = holdStart }
    func set(total: Int, offset: Int) { self.total = total; self.offset = offset }
    var isHolding: Bool { held != nil }
    func release() { holdStart = nil; held?.resume(); held = nil }

    func page(_ start: Int, _ length: Int) async throws(APIError) -> BazarrPage<Row> {
        asked.append(start)
        if holdStart == start { await withCheckedContinuation { held = $0 } }
        if let failure { throw failure }
        let end = min(start + length, total)
        return BazarrPage(items: start < end ? (start..<end).map { Row(id: $0 + offset) } : [], total: total)
    }
}

@MainActor
@Suite struct WantedListTests {
    func list(_ script: WantedScript) -> WantedList<Row> {
        WantedList(pageSize: 50) { (start: Int, length: Int) async throws(APIError) -> BazarrPage<Row> in try await script.page(start, length) }
    }

    @Test func pagesOf50() async {
        let script = WantedScript(total: 120)
        let list = list(script)
        await list.reload()
        #expect(list.state.value?.count == 50)
        #expect(list.total == 120)
        #expect(list.hasMore)
        await list.loadMore()
        await list.loadMore()
        #expect(list.state.value?.count == 120)
        #expect(!list.hasMore)
        #expect(await script.asked == [0, 50, 100])
    }

    @Test func reloadWhilePagingDropsStalePage() async {
        let script = WantedScript(total: 120)
        let list = list(script)
        await list.reload()
        await script.set(holdStart: 50)
        let paging = Task { await list.loadMore() }
        await waitFor { await script.isHolding }
        await script.set(total: 1, offset: 900)
        await list.reload()
        await script.release()
        await paging.value
        #expect(list.state.value?.map(\.id) == [900])
        #expect(!list.isLoadingMore)
    }

    @Test func removeDropsRow() async {
        let script = WantedScript(total: 3)
        let list = list(script)
        await list.reload()
        list.remove(1)
        #expect(list.state.value?.map(\.id) == [0, 2])
        #expect(list.total == 2)
    }

    @Test func cancelledReloadRestores() async {
        let script = WantedScript(total: 3)
        await script.set(failure: .cancelled)
        let list = list(script)
        await list.reload()
        guard case .idle = list.state else {
            Issue.record("expected idle, got \(list.state)")
            return
        }
    }

    @Test func failedLoadMoreKeepsRows() async {
        let script = WantedScript(total: 120)
        let list = list(script)
        await list.reload()
        await script.set(failure: .timedOut)
        await list.loadMore()
        #expect(list.state.value?.count == 50)
        #expect(list.loadMoreError == .timedOut)
    }
}
