import Core
import Foundation
import Testing
@testable import LibraryManagerCore

actor CommandScript {
    var states: [CommandState]
    var sleeps = 0
    init(_ states: [CommandState]) { self.states = states }
    func next() -> CommandState { states.count > 1 ? states.removeFirst() : states[0] }
    func slept() { sleeps += 1 }
}

@Suite struct CommandTrackerTests {
    func tracker(_ script: CommandScript, limit: Duration = .seconds(300)) -> CommandTracker {
        CommandTracker(interval: .seconds(2), limit: limit, sleep: { _ in await script.slept() })
    }

    @Test func trackerFinishesWhenCompleted() async {
        let script = CommandScript([.queued, .started, .completed])
        let outcome = await tracker(script).wait(for: 7) { id async throws(APIError) in
            CommandStatus(id: id, state: await script.next(), message: nil)
        }
        #expect(outcome == .finished(message: nil))
        #expect(await script.sleeps == 2)
    }

    @Test func trackerReportsFailureMessage() async {
        let outcome = await tracker(CommandScript([])).wait(for: 7) { id async throws(APIError) in
            CommandStatus(id: id, state: .failed, message: "Indexer down")
        }
        #expect(outcome == .failed("Indexer down"))
    }

    @Test func trackerReportsPollFailure() async {
        let outcome = await tracker(CommandScript([])).wait(for: 7) { _ async throws(APIError) -> CommandStatus in
            throw .timedOut
        }
        #expect(outcome == .failed(APIError.timedOut.userMessage))
    }

    @Test func trackerTimesOut() async {
        let script = CommandScript([.started])
        let outcome = await tracker(script, limit: .seconds(6)).wait(for: 7) { id async throws(APIError) in
            CommandStatus(id: id, state: await script.next(), message: nil)
        }
        #expect(outcome == .stillRunning)
        #expect(await script.sleeps == 3)
    }

    @Test func trackerKeepsCompletionMessage() async {
        let outcome = await tracker(CommandScript([])).wait(for: 7) { id async throws(APIError) in
            CommandStatus(id: id, state: .completed, message: "Episode search completed. 1 reports downloaded.")
        }
        #expect(outcome == .finished(message: "Episode search completed. 1 reports downloaded."))
    }
}
