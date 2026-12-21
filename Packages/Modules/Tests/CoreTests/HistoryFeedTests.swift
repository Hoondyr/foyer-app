import Foundation
import Testing
@testable import Core

@MainActor
@Suite struct HistoryFeedTests {
    let a = makeInstance("A")
    let b = makeInstance("B", kind: "radarr")

    func page(_ instance: ServiceInstance, _ days: [Double], from id: Int = 1, total: Int) -> HistoryPage {
        HistoryPage(items: days.enumerated().map { makeHistoryItem(instance, id + $0.offset, daysAgo: $0.element) }, totalRecords: total)
    }

    /// A pages slowly (1 day per page, 200 records); B has everything in one page reaching back a month.
    func sources() -> (FakeHistorySource, FakeHistorySource) {
        let sourceA = FakeHistorySource(instance: a, pages: [
            1: page(a, [0, 1], from: 1, total: 200),
            2: page(a, [2, 3], from: 3, total: 200),
        ])
        let sourceB = FakeHistorySource(instance: b, pages: [1: page(b, [0.5, 2.5, 30], total: 3)])
        return (sourceA, sourceB)
    }

    @Test func reloadMergesNewestFirst() async {
        let (sourceA, sourceB) = sources()
        let feed = HistoryFeed(sources: [sourceA, sourceB])
        await feed.reload()
        #expect(feed.hasLoaded)
        #expect(feed.items.map(\.instanceID) == [a.id, b.id, a.id])
        #expect(feed.hasMore)
        #expect(feed.failures.isEmpty)
    }

    @Test func loadMoreFetchesOnlyTheLimitingSource() async {
        let (sourceA, sourceB) = sources()
        let feed = HistoryFeed(sources: [sourceA, sourceB])
        await feed.reload()
        await feed.loadMore()
        #expect(await sourceA.calls == ["page 1 all", "page 2 all"])
        #expect(await sourceB.calls == ["page 1 all"])
        // B's 2.5-day item now fits between A's 2- and 3-day items.
        #expect(feed.items.map(\.date.timeIntervalSince1970) == [0, 0.5, 1, 2, 2.5, 3].map { 1_800_000_000 - $0 * 86_400 })
    }

    @Test func failingSourceStopsPagingOthersContinue() async {
        let (sourceA, sourceB) = sources()
        await sourceB.set(failure: .unauthorized)
        let feed = HistoryFeed(sources: [sourceA, sourceB])
        await feed.reload()
        #expect(feed.failures.map(\.instance.id) == [b.id])
        #expect(feed.items.count == 2)
        await feed.loadMore()
        #expect(feed.items.count == 4)
        #expect(await sourceB.calls == ["page 1 all"])
    }

    @Test func failureWhilePagingStopsThatSource() async {
        let (sourceA, sourceB) = sources()
        let feed = HistoryFeed(sources: [sourceA, sourceB])
        await feed.reload()
        await sourceA.set(failure: .notFound)
        await feed.loadMore()
        #expect(feed.failures.map(\.instance.id) == [a.id])
        #expect(!feed.hasMore)
        // With A stopped, B's older items show.
        #expect(feed.items.count == 5)
    }

    @Test func staleLoadMoreIsDropped() async {
        let (sourceA, sourceB) = sources()
        let feed = HistoryFeed(sources: [sourceA, sourceB])
        await feed.reload()
        await sourceA.set(holdPage: 2)
        let paging = Task { await feed.loadMore() }
        await eventually { await sourceA.isHolding }
        feed.filter = .failed
        await sourceA.set(pages: [1: page(a, [5], from: 50, total: 1)])
        await sourceB.set(pages: [1: HistoryPage(items: [], totalRecords: 0)])
        let reloading = Task { await feed.reload() }
        await eventually { await sourceA.calls.count == 3 }
        await sourceA.release()
        await paging.value
        await reloading.value
        #expect(feed.items.map(\.serverID) == [50])
        #expect(!feed.isLoadingMore)
    }

    @Test func filterIsPassedToSources() async {
        let (sourceA, sourceB) = sources()
        let feed = HistoryFeed(sources: [sourceA, sourceB])
        feed.filter = .imported
        await feed.reload()
        #expect(await sourceA.calls == ["page 1 imported"])
        #expect(await sourceB.calls == ["page 1 imported"])
    }

    @Test func secondLoadMoreWhileLoadingSendsNothing() async {
        let (sourceA, sourceB) = sources()
        let feed = HistoryFeed(sources: [sourceA, sourceB])
        await feed.reload()
        await sourceA.set(holdPage: 2)
        let first = Task { await feed.loadMore() }
        await eventually { await sourceA.isHolding }
        #expect(feed.isLoadingMore)
        await feed.loadMore()
        await sourceA.release()
        await first.value
        #expect(await sourceA.calls == ["page 1 all", "page 2 all"])
    }

    @Test func markFailedCallsItsSourceThenReloads() async throws {
        let (sourceA, sourceB) = sources()
        let feed = HistoryFeed(sources: [sourceA, sourceB])
        await feed.reload()
        let item = try #require(feed.items.first { $0.instanceID == a.id })
        try await feed.markFailed(item)
        #expect(await sourceA.calls == ["page 1 all", "failed \(item.serverID)", "page 1 all"])
        #expect(await sourceB.calls == ["page 1 all", "page 1 all"])
    }

    @Test func markFailedUnknownInstanceThrowsNotFound() async {
        let (sourceA, _) = sources()
        let feed = HistoryFeed(sources: [sourceA])
        let stranger = makeHistoryItem(b, 9, daysAgo: 1)
        await #expect(throws: APIError.notFound) { try await feed.markFailed(stranger) }
    }

    @Test func cancelledPageIsNotAFailure() async {
        let (sourceA, sourceB) = sources()
        let feed = HistoryFeed(sources: [sourceA, sourceB])
        await feed.reload()
        await sourceA.set(failure: .cancelled)
        await feed.loadMore()
        #expect(feed.failures.isEmpty)
        #expect(feed.hasMore)
        #expect(!feed.isLoadingMore)
        await sourceA.set(failure: nil)
        await feed.loadMore()
        #expect(await sourceA.calls == ["page 1 all", "page 2 all", "page 2 all"])
        #expect(feed.items.count == 6)
    }

    @Test func cancelledReloadIsNotAFailure() async {
        let (sourceA, sourceB) = sources()
        await sourceB.set(failure: .cancelled)
        let feed = HistoryFeed(sources: [sourceA, sourceB])
        await feed.reload()
        #expect(feed.failures.isEmpty)
    }

    @Test func loadMoreDuringReloadSendsNothing() async {
        let (sourceA, sourceB) = sources()
        let feed = HistoryFeed(sources: [sourceA, sourceB])
        await feed.reload()
        await sourceA.set(holdPage: 1)
        let reloading = Task { await feed.reload() }
        await eventually { await sourceA.isHolding }
        await feed.loadMore()
        await sourceA.release()
        await reloading.value
        #expect(await sourceA.calls == ["page 1 all", "page 1 all"])
    }

    @Test func pageLoadsCountsEveryLoadMore() async {
        let (sourceA, sourceB) = sources()
        let feed = HistoryFeed(sources: [sourceA, sourceB])
        await feed.reload()
        #expect(feed.pageLoads == 0)
        await feed.loadMore()
        #expect(feed.pageLoads == 1)
    }

    @Test func filterChangeClearsOldRows() async {
        let (sourceA, sourceB) = sources()
        let feed = HistoryFeed(sources: [sourceA, sourceB])
        await feed.reload()
        // The same filter keeps its rows while it reloads.
        await sourceA.set(holdPage: 1)
        let same = Task { await feed.reload() }
        await eventually { await sourceA.isHolding }
        #expect(!feed.items.isEmpty)
        #expect(feed.hasLoaded)
        await sourceA.release()
        await same.value
        // A new filter drops the old rows at once and shows loading.
        feed.filter = .failed
        await sourceA.set(holdPage: 1)
        let changed = Task { await feed.reload() }
        await eventually { await sourceA.isHolding }
        #expect(feed.items.isEmpty)
        #expect(!feed.hasLoaded)
        #expect(!feed.hasMore)
        await sourceA.release()
        await changed.value
        #expect(feed.hasLoaded)
    }

    @Test func markFailedSkipsNonGrabs() async throws {
        let (sourceA, _) = sources()
        let feed = HistoryFeed(sources: [sourceA])
        await feed.reload()
        try await feed.markFailed(makeHistoryItem(a, 1, daysAgo: 0, event: .imported))
        #expect(await sourceA.calls == ["page 1 all"])
    }

    @Test func filterChangeClearsOldFailures() async {
        let (sourceA, sourceB) = sources()
        await sourceB.set(failure: .server(status: 500, message: nil))
        let feed = HistoryFeed(sources: [sourceA, sourceB])
        await feed.reload()
        #expect(feed.failures.count == 1)
        await sourceB.set(failure: nil)
        feed.filter = .failed
        await sourceA.set(holdPage: 1)
        let changed = Task { await feed.reload() }
        await eventually { await sourceA.isHolding }
        #expect(feed.failures.isEmpty)
        await sourceA.release()
        await changed.value
    }
}
