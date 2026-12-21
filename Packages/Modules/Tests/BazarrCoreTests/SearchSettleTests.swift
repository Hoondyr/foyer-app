import Core
import Foundation
import Testing
@testable import BazarrCore

/// Counts calls from a nonisolated closure.
final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Int] = []
    func add(_ value: Int) { lock.withLock { values.append(value) } }
    var all: [Int] { lock.withLock { values } }
}

@Suite struct SearchSettleTests {
    @Test func doneOnSecondPoll() async throws {
        let pauses = Counter()
        let checks = Counter()
        let result = try await SearchSettle.wait(polls: 5, pause: { pauses.add($0) }, isDone: { () async throws(APIError) -> Bool in
            checks.add(0)
            return checks.all.count == 2
        }, isIdle: { () async throws(APIError) -> Bool in false })
        #expect(result == .done)
        #expect(pauses.all == [0, 1])
    }

    @Test func idleQueueStopsWaiting() async throws {
        let result = try await SearchSettle.wait(polls: 5, pause: { _ in }, isDone: { () async throws(APIError) -> Bool in false },
                                                 isIdle: { () async throws(APIError) -> Bool in true })
        #expect(result == .queueIdle)
    }

    @Test func givesUpAfterPolls() async throws {
        let pauses = Counter()
        let result = try await SearchSettle.wait(polls: 3, pause: { pauses.add($0) }, isDone: { () async throws(APIError) -> Bool in false },
                                                 isIdle: { () async throws(APIError) -> Bool in false })
        #expect(result == .gaveUp)
        #expect(pauses.all == [0, 1, 2])
    }

    @Test func doneJustAfterQueueEmptiesCountsAsDone() async throws {
        let checks = Counter()
        // The job finishes between the done check and the queue check.
        let result = try await SearchSettle.wait(polls: 3, pause: { _ in }, isDone: { () async throws(APIError) -> Bool in
            checks.add(0)
            return checks.all.count >= 2
        }, isIdle: { () async throws(APIError) -> Bool in true })
        #expect(result == .done)
    }

    @Test func delaysBackOff() {
        #expect(SearchSettle.delays.count >= 5)
        #expect(SearchSettle.delays == SearchSettle.delays.sorted())
    }
}
