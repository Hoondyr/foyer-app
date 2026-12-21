import Core
import Testing
@testable import LibraryManagerCore

@Suite struct RefreshDownloadClientsTests {
    actor Log {
        var entries: [String] = []
        func add(_ entry: String) { entries.append(entry) }
    }

    let fast = CommandTracker(interval: .milliseconds(1), limit: .seconds(1), sleep: { _ in })

    @Test func waitsForTheCommandToFinish() async {
        let log = Log()
        await refreshDownloadClients(
            start: { () async throws(APIError) -> Int? in await log.add("start"); return 4 },
            status: { id async throws(APIError) -> CommandStatus in
                await log.add("status/\(id)")
                let count = await log.entries.count
                return CommandStatus(id: id, state: count < 3 ? .started : .completed, message: nil)
            },
            tracker: fast
        )
        #expect(await log.entries == ["start", "status/4", "status/4"])
    }

    @Test func noIDOrAFailedStartAsksNothingMore() async {
        let log = Log()
        await refreshDownloadClients(
            start: { () async throws(APIError) -> Int? in nil },
            status: { id async throws(APIError) -> CommandStatus in await log.add("status"); return CommandStatus(id: id, state: .completed, message: nil) },
            tracker: fast
        )
        await refreshDownloadClients(
            start: { () async throws(APIError) -> Int? in throw .unreachable("x") },
            status: { id async throws(APIError) -> CommandStatus in await log.add("status"); return CommandStatus(id: id, state: .completed, message: nil) },
            tracker: fast
        )
        #expect(await log.entries.isEmpty)
    }
}
