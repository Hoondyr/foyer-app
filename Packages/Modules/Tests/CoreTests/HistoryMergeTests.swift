import Foundation
import Testing
@testable import Core

func makeHistoryItem(_ instance: ServiceInstance, _ id: Int, daysAgo: Double, event: HistoryEvent = .grabbed) -> HistoryItem {
    HistoryItem(
        id: "\(instance.kindID)-\(instance.id.uuidString.lowercased())-h-\(id)", serverID: id, event: event,
        date: Date(timeIntervalSince1970: 1_800_000_000 - daysAgo * 86_400),
        mediaTitle: "Media \(id)", episode: nil, sourceTitle: "Release \(id)", quality: nil, source: nil,
        details: [], instanceID: instance.id, kindID: instance.kindID, mediaID: nil
    )
}

@Suite struct HistoryMergeTests {
    let a = makeInstance("A")
    let b = makeInstance("B", kind: "radarr")

    /// A: 0, 0.5, 1 days ago with 100 records in all. B: 0.25, 10, 30 days ago, all of B.
    func merged() -> HistoryMerge {
        var merge = HistoryMerge()
        merge.append(HistoryPage(items: [0, 0.5, 1].enumerated().map { makeHistoryItem(a, $0.offset, daysAgo: $0.element) }, totalRecords: 100), to: a.id, pageSize: 3)
        merge.append(HistoryPage(items: [0.25, 10, 30].enumerated().map { makeHistoryItem(b, $0.offset, daysAgo: $0.element) }, totalRecords: 3), to: b.id, pageSize: 3)
        return merge
    }

    @Test func visibleStopsAtSlowestSource() {
        let merge = merged()
        let oldestA = makeHistoryItem(a, 2, daysAgo: 1).date
        #expect(merge.cutoff == oldestA)
        #expect(merge.visible.map(\.sourceTitle) == ["Release 0", "Release 0", "Release 1", "Release 2"])
        #expect(merge.visible.map(\.instanceID) == [a.id, b.id, a.id, a.id])
        #expect(merge.hasMore)
    }

    @Test func noCutoffWhenAllLoaded() {
        var merge = HistoryMerge()
        merge.append(HistoryPage(items: [makeHistoryItem(a, 1, daysAgo: 1)], totalRecords: 1), to: a.id, pageSize: 50)
        merge.append(HistoryPage(items: [makeHistoryItem(b, 1, daysAgo: 5)], totalRecords: 1), to: b.id, pageSize: 50)
        #expect(merge.cutoff == nil)
        #expect(merge.visible.count == 2)
        #expect(!merge.hasMore)
    }

    @Test func lanesToLoadIsTheLimitingLane() {
        #expect(merged().lanesToLoad == [a.id])
    }

    @Test func nextPageCountsUp() {
        #expect(merged().lanes[a.id]?.nextPage == 2)
    }

    @Test func emptyPageEndsLane() {
        var merge = merged()
        merge.append(HistoryPage(items: [], totalRecords: 100), to: a.id, pageSize: 3)
        #expect(merge.lanes[a.id]?.hasMore == false)
        #expect(!merge.hasMore)
        #expect(merge.visible.count == 6)
    }

    @Test func stopPagingDropsCutoff() {
        var merge = merged()
        merge.stopPaging(a.id)
        #expect(merge.cutoff == nil)
        #expect(merge.visible.count == 6)
    }

    @Test func tiesOrderById() {
        var merge = HistoryMerge()
        let first = makeHistoryItem(a, 2, daysAgo: 1)
        let second = makeHistoryItem(a, 1, daysAgo: 1)
        merge.append(HistoryPage(items: [first, second], totalRecords: 2), to: a.id, pageSize: 50)
        #expect(merge.visible.map(\.serverID) == [1, 2])
    }

    @Test func overlappingPagesAreNotDuplicated() {
        var merge = HistoryMerge()
        merge.append(HistoryPage(items: [makeHistoryItem(a, 1, daysAgo: 1), makeHistoryItem(a, 2, daysAgo: 2)], totalRecords: 10), to: a.id, pageSize: 2)
        // A new event pushed record 2 onto page 2.
        merge.append(HistoryPage(items: [makeHistoryItem(a, 2, daysAgo: 2), makeHistoryItem(a, 3, daysAgo: 3)], totalRecords: 11), to: a.id, pageSize: 2)
        #expect(merge.visible.map(\.serverID) == [1, 2, 3])
    }
}
