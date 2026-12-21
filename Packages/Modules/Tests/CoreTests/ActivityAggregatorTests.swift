import Foundation
import Testing
@testable import Core

@Suite struct ActivityAggregatorTests {
    @Test func activityOrdersDownloadingFirstThenByTimeLeft() async {
        let a = makeInstance("A")
        let source = FakeActivitySource(instance: a, items: [
            makeItem("queued", .queued, instance: a),
            makeItem("slow", .downloading, timeLeft: .seconds(600), instance: a),
            makeItem("fast", .downloading, timeLeft: .seconds(120), instance: a),
            makeItem("broken", .failed, instance: a),
        ])
        let result = await ActivityAggregator.load(sources: [source])
        #expect(result.items.map(\.title) == ["fast", "slow", "broken", "queued"])
    }

    @Test func fullStatusOrder() async {
        let a = makeInstance("A")
        let statuses: [ActivityStatus] = [.unknown, .completed, .queued, .paused, .failed, .warning, .importing, .downloading]
        let source = FakeActivitySource(instance: a, items: statuses.map { makeItem($0.rawValue, $0, instance: a) })
        let result = await ActivityAggregator.load(sources: [source])
        #expect(result.items.map(\.status) == [.downloading, .importing, .warning, .failed, .paused, .queued, .completed, .unknown])
    }

    @Test func missingTimeLeftSortsLastThenByTitle() async {
        let a = makeInstance("A")
        let source = FakeActivitySource(instance: a, items: [
            makeItem("b-none", .downloading, instance: a),
            makeItem("a-none", .downloading, instance: a),
            makeItem("timed", .downloading, timeLeft: .seconds(5), instance: a),
        ])
        let result = await ActivityAggregator.load(sources: [source])
        #expect(result.items.map(\.title) == ["timed", "a-none", "b-none"])
    }

    @Test func activityPartialFailure() async {
        let a = makeInstance("A")
        let b = makeInstance("B", kind: "radarr")
        let sources: [any ActivitySource] = [
            FakeActivitySource(instance: a, items: [makeItem("x", .downloading, instance: a)]),
            FakeActivitySource(instance: b, error: .unreachable("down")),
        ]
        let result = await ActivityAggregator.load(sources: sources)
        #expect(result.items.map(\.title) == ["x"])
        #expect(result.failures == [SourceFailure(instance: b, error: .unreachable("down"))])
    }
}
