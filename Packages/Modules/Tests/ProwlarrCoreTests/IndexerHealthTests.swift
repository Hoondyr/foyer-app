import Core
import Foundation
import LibraryManagerCore
import Testing
@testable import ProwlarrCore

@Suite struct IndexerHealthTests {
    func with(_ indexer: ProwlarrIndexer, till: Date?, since: Date? = nil) -> ProwlarrIndexer {
        var copy = indexer
        copy.status = IndexerStatus(indexerId: indexer.id, disabledTill: till, initialFailure: since)
        return copy
    }

    @Test func disabledWins() {
        let off = with(indexer(1, "A", enable: false), till: fixedNow.addingTimeInterval(600))
        #expect(IndexerState.of(off, now: fixedNow) == .disabled)
    }

    @Test func futureBackOffIsFailing() {
        let till = fixedNow.addingTimeInterval(600), since = fixedNow.addingTimeInterval(-3600)
        let failing = with(indexer(1, "A"), till: till, since: since)
        #expect(IndexerState.of(failing, now: fixedNow) == .failing(until: till, since: since))
    }

    @Test func expiredBackOffIsWorking() {
        let ended = with(indexer(1, "A"), till: fixedNow.addingTimeInterval(-1))
        #expect(IndexerState.of(ended, now: fixedNow) == .working)
        #expect(IndexerState.of(indexer(2, "B"), now: fixedNow) == .working)
    }

    @Test func lines() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        #expect(IndexerState.working.line(now: fixedNow, calendar: calendar) == nil)
        #expect(IndexerState.disabled.line(now: fixedNow, calendar: calendar) == "Disabled")
        let line = IndexerState.failing(until: fixedNow.addingTimeInterval(600), since: nil).line(now: fixedNow, calendar: calendar)
        #expect(line?.hasPrefix("Disabled until ") == true)
        #expect(IndexerState.failing(until: nil, since: fixedNow).line(now: fixedNow, calendar: calendar)?.hasPrefix("Failing since ") == true)
    }

    @Test func summaryCountsEnabledOnly() {
        let rows = [
            Served(server: mainServer, item: indexer(1, "A")),
            Served(server: mainServer, item: indexer(2, "B", enable: false)),
            Served(server: mainServer, item: with(indexer(3, "C"), till: fixedNow.addingTimeInterval(60))),
        ]
        let summary = IndexerHealthSummary.make(rows, now: fixedNow)
        #expect(summary.working == 1)
        #expect(summary.enabled == 2)
        #expect(summary.failing.map(\.id) == [sid(3)])
    }

    @Test func summaryAcrossServers() {
        let rows = [
            Served(server: mainServer, item: indexer(1, "Alpha")),
            Served(server: mainServer, item: indexer(2, "Beta")),
            Served(server: otherServer, item: indexer(1, "Alpha")),
            Served(server: otherServer, item: with(indexer(2, "Beta"), till: fixedNow.addingTimeInterval(60))),
        ]
        let summary = IndexerHealthSummary.make(rows, now: fixedNow)
        #expect(summary.working == 3)
        #expect(summary.enabled == 4)
        #expect(summary.failing.map(\.id) == [sid(2, on: otherServer)])
        #expect(summary.failing.first?.server.name == "B")
    }

    @Test func joinedMatchesByIndexer() {
        let joined = ProwlarrIndexer.joined([indexer(1, "A"), indexer(2, "B")], [IndexerStatus(indexerId: 2, disabledTill: fixedNow)])
        #expect(joined[0].status == nil)
        #expect(joined[1].status?.disabledTill == fixedNow)
    }
}
