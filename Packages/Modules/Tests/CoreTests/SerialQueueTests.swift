import Testing
@testable import Core

@MainActor
@Suite struct SerialQueueTests {
    @MainActor final class Log { var lines: [String] = [] }

    @Test func runsOperationsOneAtATime() async {
        let queue = SerialQueue()
        let log = Log()
        async let first: Void = queue.run {
            log.lines.append("a-start")
            for _ in 0..<20 { await Task.yield() }
            log.lines.append("a-end")
        }
        async let second: Void = queue.run {
            log.lines.append("b-start")
            log.lines.append("b-end")
        }
        _ = await (first, second)
        // The two `async let` children may reach `run` in either order; what matters is that
        // one finishes before the other starts.
        let inOrder = ["a-start", "a-end", "b-start", "b-end"]
        let reversed = ["b-start", "b-end", "a-start", "a-end"]
        #expect(log.lines == inOrder || log.lines == reversed)
    }
}
