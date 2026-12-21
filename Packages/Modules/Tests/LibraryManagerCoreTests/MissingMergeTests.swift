import Core
import Foundation
import Testing
@testable import LibraryManagerCore

/// Missing rows from several servers merged in the service's own order.
@Suite struct MissingMergeTests {
    struct Row: Identifiable, Sendable { let id: Int; let rank: Int }
    let a = ServerTag(id: UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!, name: "A")
    let b = ServerTag(id: UUID(uuidString: "00000000-0000-0000-0000-00000000000B")!, name: "B")

    func page(_ ranks: [Int], total: Int, page: Int = 1) -> PagedRecords<Row> {
        PagedRecords(page: page, pageSize: 2, totalRecords: total, records: ranks.map { Row(id: $0, rank: $0) })
    }

    func merge() -> MissingMerge<Row> {
        MissingMerge(order: { $0.rank < $1.rank })
    }

    @Test func nextPageNeverInsertsAboveShown() {
        var m = merge()
        m.append(page([1, 5], total: 4), from: a, pageSize: 2)
        m.append(page([2, 3], total: 2), from: b, pageSize: 2)
        // A still has pages and its last row is 5, so nothing past 5 can show yet; 2 and 3 can.
        #expect(m.visible.map(\.item.rank) == [1, 2, 3, 5])
        m.append(page([6, 7], total: 4, page: 2), from: a, pageSize: 2)
        #expect(m.visible.map(\.item.rank) == [1, 2, 3, 5, 6, 7])
    }

    @Test func rowsPastTheCutoffWait() {
        var m = merge()
        m.append(page([1, 2], total: 4), from: a, pageSize: 2)
        m.append(page([3, 9], total: 2), from: b, pageSize: 2)
        // A's next page could hold 4..8, so 3 and 9 wait.
        #expect(m.visible.map(\.item.rank) == [1, 2])
        #expect(m.hasMore)
    }

    @Test func finishedServerDoesNotHoldOthersBack() {
        var m = merge()
        m.append(page([1, 2], total: 2), from: a, pageSize: 2)
        m.append(page([3, 4], total: 2), from: b, pageSize: 2)
        #expect(m.visible.map(\.item.rank) == [1, 2, 3, 4])
        #expect(!m.hasMore)
        #expect(m.lanesToLoad.isEmpty)
    }

    @Test func lanesToLoadIsTheOneHoldingTheCutoff() {
        var m = merge()
        m.append(page([1, 2], total: 6), from: a, pageSize: 2)
        m.append(page([3, 4], total: 6), from: b, pageSize: 2)
        #expect(m.lanesToLoad == [a.id])
        #expect(m.nextPage(a.id) == 2)
    }

    @Test func stoppedServerIsFinished() {
        var m = merge()
        m.append(page([1, 2], total: 6), from: a, pageSize: 2)
        m.append(page([3], total: 1), from: b, pageSize: 2)
        m.stopPaging(a.id)
        #expect(m.visible.map(\.item.rank) == [1, 2, 3])
        #expect(!m.hasMore)
    }

    @Test func duplicatesAcrossServersAreTwoRows() {
        var m = merge()
        m.append(page([1], total: 1), from: a, pageSize: 2)
        m.append(page([1], total: 1), from: b, pageSize: 2)
        #expect(m.visible.map(\.id) == [ServedID(server: a.id, item: 1), ServedID(server: b.id, item: 1)])
    }

    @Test func repeatedRowInALaneIsDropped() {
        var m = merge()
        m.append(page([1, 2], total: 4), from: a, pageSize: 2)
        m.append(page([2, 3], total: 4, page: 2), from: a, pageSize: 2)
        #expect(m.visible.map(\.item.rank) == [1, 2, 3])
    }

    @Test func removeAfterUnmonitorShiftsOnlyThatServer() {
        var m = merge()
        m.append(page([1, 2], total: 6), from: a, pageSize: 2)
        m.append(page([3, 4], total: 6), from: b, pageSize: 2)
        m.remove(ServedID(server: a.id, item: 1))
        #expect(m.visible.map(\.item.rank) == [2])
        #expect(m.totalRecords == 11)
        // A's later rows moved up one place, so its next load steps back a page.
        #expect(m.nextPage(a.id) == 1)
        #expect(m.nextPage(b.id) == 2)
    }

    @Test func totalAddsServers() {
        var m = merge()
        m.append(page([1, 2], total: 40), from: a, pageSize: 2)
        m.append(page([3], total: 1), from: b, pageSize: 2)
        #expect(m.totalRecords == 41)
    }
}

/// Review findings: ties across servers and unmonitors must not move rows in above what's shown.
@Suite struct MissingMergeReviewTests {
    struct Row: Identifiable, Sendable { let id: Int; let rank: Int }
    let a = ServerTag(id: UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!, name: "A")
    let b = ServerTag(id: UUID(uuidString: "00000000-0000-0000-0000-00000000000B")!, name: "B")

    func page(_ rows: [(Int, Int)], total: Int, page: Int = 1) -> PagedRecords<Row> {
        PagedRecords(page: page, pageSize: 2, totalRecords: total, records: rows.map { Row(id: $0.0, rank: $0.1) })
    }

    @Test func tiesAcrossServersNeverInsertAboveShown() {
        var m = MissingMerge<Row>(order: { $0.rank < $1.rank })
        m.append(page([(1, 5), (2, 5)], total: 4), from: a, pageSize: 2)
        m.append(page([(3, 5), (4, 5)], total: 2), from: b, pageSize: 2)
        // A may still send more rank-5 rows, which sort before B's, so B's wait.
        #expect(m.visible.map(\.item.id) == [1, 2])
        m.append(page([(5, 5), (6, 6)], total: 4, page: 2), from: a, pageSize: 2)
        #expect(m.visible.map(\.item.id) == [1, 2, 5, 3, 4, 6])
    }

    @Test func unmonitorDoesNotHideOtherServersRows() {
        var m = MissingMerge<Row>(order: { $0.rank < $1.rank })
        m.append(page([(1, 1), (4, 4)], total: 6), from: a, pageSize: 2)
        m.append(page([(2, 2), (3, 3)], total: 2), from: b, pageSize: 2)
        #expect(m.visible.map(\.item.id) == [1, 2, 3, 4])
        m.remove(ServedID(server: a.id, item: 4))
        #expect(m.visible.map(\.item.id) == [1, 2, 3])
        #expect(m.lanesToLoad == [a.id])
    }

    @Test func serverWithAllRowsRemovedStillShowsOthersUpToItsLastPage() {
        var m = MissingMerge<Row>(order: { $0.rank < $1.rank })
        m.append(page([(1, 1), (5, 5)], total: 6), from: a, pageSize: 2)
        m.append(page([(2, 2)], total: 1), from: b, pageSize: 2)
        m.remove(ServedID(server: a.id, item: 1))
        m.remove(ServedID(server: a.id, item: 5))
        #expect(m.visible.map(\.item.id) == [2])
        #expect(m.hasMore)
    }
}
