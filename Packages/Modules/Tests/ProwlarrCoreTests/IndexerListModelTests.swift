import Core
import Foundation
import LibraryManagerCore
import Testing
@testable import ProwlarrCore

@MainActor
@Suite struct IndexerListModelTests {
    func model(_ fakes: [(ServerTag, FakeProwlarr)]) -> IndexerListModel {
        IndexerListModel(servers: fakes.map { ServerClient(tag: $0.0, client: $0.1 as any ProwlarrServicing) }, now: { fixedNow })
    }

    @Test func loadJoinsStatus() async {
        let fake = FakeProwlarr()
        await fake.set(indexers: [indexer(1, "A"), indexer(2, "B")], statuses: [IndexerStatus(indexerId: 2, disabledTill: fixedNow.addingTimeInterval(60))])
        let list = model([(mainServer, fake)])
        await list.load()
        #expect(list.visible.map(\.item.name) == ["A", "B"])
        #expect(list.state(of: list.visible[1]).isFailing)
        #expect(list.summary.working == 1)
    }

    @Test func cancelledLoadKeepsPrevious() async {
        let fake = FakeProwlarr()
        await fake.set(indexers: [indexer(1, "A")])
        let list = model([(mainServer, fake)])
        await list.load()
        await fake.set(failure: .cancelled)
        await list.load()
        #expect(list.state.value?.count == 1)
        if case .failed = list.state { Issue.record("a cancelled load isn't a failure") }
    }

    @Test func failingServerListedNotHidden() async {
        let good = FakeProwlarr(), bad = FakeProwlarr()
        await good.set(indexers: [indexer(1, "A")])
        await bad.set(failure: .unreachable("down"))
        let list = model([(mainServer, good), (otherServer, bad)])
        await list.load()
        #expect(list.visible.map(\.id) == [sid(1)])
        #expect(list.failures.map(\.server) == [otherServer])
    }

    @Test func toggleUpdatesRowAtOnce() async throws {
        let fake = FakeProwlarr()
        await fake.set(indexers: [indexer(1, "A")])
        let list = model([(mainServer, fake)])
        await list.load()
        try await list.setEnabled(sid(1), false)
        #expect(list.row(sid(1))?.item.enable == false)
        #expect(await fake.calls.contains("enable 1 false"))
    }

    @Test func failedToggleRestores() async {
        let fake = FakeProwlarr()
        await fake.set(indexers: [indexer(1, "A")])
        let list = model([(mainServer, fake)])
        await list.load()
        await fake.set(writeFailure: .server(status: 500, message: "nope"))
        await #expect(throws: APIError.server(status: 500, message: "nope")) { try await list.setEnabled(sid(1), false) }
        #expect(list.row(sid(1))?.item.enable == true)
    }

    @Test func deleteRemovesRowOnRightServer() async throws {
        let a = FakeProwlarr(), b = FakeProwlarr()
        await a.set(indexers: [indexer(1, "A")])
        await b.set(indexers: [indexer(1, "A")])
        let list = model([(mainServer, a), (otherServer, b)])
        await list.load()
        try await list.delete(sid(1, on: otherServer))
        #expect(list.visible.map(\.id) == [sid(1)])
        #expect(await b.calls.contains("delete 1"))
        #expect(await !a.calls.contains("delete 1"))
    }

    @Test func filterFailing() async {
        let fake = FakeProwlarr()
        await fake.set(indexers: [indexer(1, "A"), indexer(2, "B"), indexer(3, "C", enable: false)],
                       statuses: [IndexerStatus(indexerId: 2, disabledTill: fixedNow.addingTimeInterval(60))])
        let list = model([(mainServer, fake)])
        await list.load()
        list.filter = .failing
        #expect(list.visible.map(\.item.name) == ["B"])
        list.filter = .disabled
        #expect(list.visible.map(\.item.name) == ["C"])
        list.filter = .enabled
        #expect(list.visible.map(\.item.name) == ["A", "B"])
    }

    @Test func sortPriorityThenName() async {
        let fake = FakeProwlarr()
        await fake.set(indexers: [indexer(1, "Zed", priority: 10), indexer(2, "Beta", priority: 25), indexer(3, "Alpha", priority: 25)])
        let list = model([(mainServer, fake)])
        await list.load()
        list.sort = .priority
        #expect(list.visible.map(\.item.name) == ["Zed", "Alpha", "Beta"])
        list.sort = .name
        #expect(list.visible.map(\.item.name) == ["Alpha", "Beta", "Zed"])
    }

    @Test func testAllMessage() async {
        let a = FakeProwlarr(), b = FakeProwlarr()
        await a.set(indexers: [indexer(4, "1337x"), indexer(7, "NZBgeek")])
        await a.set(testResults: [IndexerTestResult(id: 4, isValid: true), IndexerTestResult(id: 7, isValid: false, failures: ["Unable to connect"])])
        await b.set(indexers: [indexer(1, "Other")])
        await b.set(testResults: [IndexerTestResult(id: 1, isValid: true)])
        let list = model([(mainServer, a), (otherServer, b)])
        await list.load()
        let outcome = await list.testAll()
        #expect(outcome.passed == 2)
        #expect(outcome.failed.map(\.name) == ["NZBgeek"])
        #expect(outcome.failed.first?.message == "Unable to connect")
        #expect(outcome.isFailure)
        #expect(outcome.message == "1 indexer failed: NZBgeek on A")

        await a.set(testResults: [IndexerTestResult(id: 4, isValid: true)])
        let passed = await list.testAll()
        #expect(passed.message == "All 2 indexers passed.")
        #expect(!passed.isFailure)
    }

    @Test func testAllWithNothingEnabled() async {
        let a = FakeProwlarr()
        let list = model([(mainServer, a)])
        await list.load()
        let outcome = await list.testAll()
        #expect(outcome.message == "No enabled indexers to test.")
        #expect(!outcome.isFailure)
    }

    @Test func toggleOfMissingRowThrows() async {
        let fake = FakeProwlarr()
        let list = model([(mainServer, fake)])
        await list.load()
        await #expect(throws: APIError.notFound) { try await list.setEnabled(sid(9), false) }
        #expect(await fake.calls.allSatisfy { !$0.hasPrefix("enable") })
    }
}
