import Core
import Foundation
import LibraryManagerCore
import Testing
@testable import ProwlarrCore

@MainActor
@Suite struct ProwlarrSearchModelTests {
    func model(_ fakes: [(ServerTag, FakeProwlarr)]) -> ProwlarrSearchModel {
        ProwlarrSearchModel(servers: fakes.map { ServerClient(tag: $0.0, client: $0.1 as any ProwlarrServicing) })
    }

    @Test func searchMergesServers() async {
        let a = FakeProwlarr(), b = FakeProwlarr()
        await a.set(releases: [release("1", title: "Dune A", seeders: 5)], for: "dune")
        await b.set(releases: [release("1", title: "Dune B", seeders: 50)], for: "dune")
        let search = model([(mainServer, a), (otherServer, b)])
        search.query = " dune "
        await search.search()
        #expect(search.results.map(\.release.title) == ["Dune B", "Dune A"])
        #expect(search.results.map(\.server) == [otherServer, mainServer])
        #expect(Set(search.results.map(\.id)).count == 2)
    }

    @Test func blankQueryDoesNothing() async {
        let a = FakeProwlarr()
        let search = model([(mainServer, a)])
        search.query = "  "
        await search.search()
        #expect(!search.hasSearched)
        #expect(await a.calls.isEmpty)
    }

    @Test func newerSearchWins() async {
        let a = FakeProwlarr()
        await a.set(releases: [release("1", title: "Old")], for: "old")
        await a.set(releases: [release("2", title: "New")], for: "new")
        await a.set(holdSearches: true)
        let search = model([(mainServer, a)])
        search.query = "old"
        let first = Task { await search.search() }
        while await a.heldCount < 1 { await Task.yield() }
        await a.set(holdSearches: false)
        search.query = "new"
        await search.search()
        await a.releaseHeld()
        await first.value
        #expect(search.results.map(\.release.title) == ["New"])
    }

    @Test func cancelledSearchKeepsNothing() async {
        let a = FakeProwlarr()
        await a.set(releases: [release("1", title: "Dune")], for: "dune")
        await a.set(holdSearches: true)
        let search = model([(mainServer, a)])
        search.query = "dune"
        let running = Task { await search.search() }
        while await a.heldCount < 1 { await Task.yield() }
        running.cancel()
        await a.releaseHeld()
        await running.value
        #expect(!search.hasSearched)
        #expect(search.failures.isEmpty)
    }

    @Test func sortSeedersThenTitle() async {
        let a = FakeProwlarr()
        await a.set(releases: [
            release("1", title: "B", seeders: 10, size: 5, grabs: 1),
            release("2", title: "A", seeders: 10, size: 9, grabs: 3),
            release("3", title: "C", seeders: nil, size: 1, grabs: nil),
        ], for: "x")
        let search = model([(mainServer, a)])
        search.query = "x"
        await search.search()
        #expect(search.results.map(\.release.title) == ["A", "B", "C"])
        search.sort = .size
        #expect(search.results.map(\.release.title) == ["A", "B", "C"])
        search.sort = .grabs
        #expect(search.results.map(\.release.title) == ["A", "B", "C"])
        search.sort = .title
        #expect(search.results.map(\.release.title) == ["A", "B", "C"])
    }

    @Test func picksAndCategoriesAreSent() async {
        let a = FakeProwlarr(), b = FakeProwlarr()
        let search = model([(mainServer, a), (otherServer, b)])
        search.query = "dune"
        search.categories = [.tv, .movies]
        search.indexerIDs = [mainServer.id: [7, 4]]
        await search.search()
        #expect(await a.calls == ["search dune [2000, 5000] [4, 7]"])
        #expect(await b.calls == ["search dune [2000, 5000] []"])
    }

    @Test func allServersFailingIsAFailure() async {
        let a = FakeProwlarr()
        await a.set(failure: .unreachable("down"))
        let search = model([(mainServer, a)])
        search.query = "dune"
        await search.search()
        guard case .failed(.unreachable(_), _) = search.state else {
            Issue.record("expected a failure, got \(search.state)")
            return
        }
    }

    @Test func grabCallsRightServer() async throws {
        let a = FakeProwlarr(), b = FakeProwlarr()
        await b.set(releases: [release("g", indexer: 7, title: "Dune")], for: "dune")
        let search = model([(mainServer, a), (otherServer, b)])
        search.query = "dune"
        await search.search()
        try await search.grab(try #require(search.results.first))
        #expect(await b.calls.last == "grab 7_g")
        #expect(await !a.calls.contains { $0.hasPrefix("grab") })
    }

    @Test func historyOrderAcrossServers() {
        let early = ProwlarrHistoryRecord(id: 9, indexerId: 1, date: fixedNow, eventType: .indexerQuery)
        let late = ProwlarrHistoryRecord(id: 1, indexerId: 1, date: fixedNow.addingTimeInterval(1), eventType: .indexerQuery)
        let tie = ProwlarrHistoryRecord(id: 10, indexerId: 1, date: fixedNow, eventType: .indexerQuery)
        #expect([early, late, tie].sorted(by: ProwlarrHistoryRecord.newestFirst).map(\.id) == [1, 10, 9])
    }

    @Test func historyFilterEvents() {
        #expect(ProwlarrHistoryFilter.all.event == nil)
        #expect(ProwlarrHistoryFilter.grabs.event?.filterValue == 1)
        #expect(ProwlarrHistoryFilter.rss.event?.filterValue == 3)
    }
}
