import Core
import LibraryManagerCore
import SharedUI

extension FeedbackCenter {
    /// Starts a server search command and follows it until it ends, updating the banner.
    public func search(
        _ label: String,
        start: () async throws(APIError) -> Int?,
        status: @escaping @Sendable (Int) async throws(APIError) -> CommandStatus
    ) async {
        await command(.search(label), start: start, status: status)
    }

    /// Starts a server command and follows it until it ends, updating the banner.
    /// Returns whether the command was started, so the caller knows to reload.
    @discardableResult
    public func command(
        _ words: CommandFeedback,
        start: () async throws(APIError) -> Int?,
        status: @escaping @Sendable (Int) async throws(APIError) -> CommandStatus
    ) async -> Bool {
        begin(words.working)
        let id: Int?
        do throws(APIError) {
            id = try await start()
        } catch {
            fail(error)
            return false
        }
        var outcome: CommandOutcome?
        if let id { outcome = await CommandTracker().wait(for: id, status: status) }
        let result = words.result(outcome)
        if result.isFailure { fail(result.text) } else { succeed(result.text) }
        return true
    }
}
