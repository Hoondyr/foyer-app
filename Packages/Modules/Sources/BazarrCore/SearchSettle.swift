import Core
import Foundation

/// What a search came to, as far as the app can tell.
public enum SearchOutcome: Sendable, Equatable {
    case found
    /// Bazarr finished every queued job and the subtitles are still missing.
    case notFound
    /// Bazarr is still busy after the app stopped waiting.
    case stillSearching
}

/// Bazarr queues searches and downloads and answers at once, so the app polls the item (and
/// Bazarr's job queue) with backoff to learn how a search ended.
public enum SearchSettle {
    public enum Result: Sendable, Equatable {
        /// The item shows what was searched for.
        case done
        /// No job is pending or running, and the item still lacks it.
        case queueIdle
        /// Still busy after every poll.
        case gaveUp
    }

    /// Waits before each poll: about 45 seconds in all.
    public static let delays: [Duration] = [.seconds(1), .seconds(2), .seconds(3), .seconds(4), .seconds(5), .seconds(10), .seconds(10), .seconds(10)]

    /// Sleeps for the poll's delay. A cancelled sleep ends early; the next check then throws.
    @Sendable public static func sleep(_ poll: Int) async {
        try? await Task.sleep(for: delays[min(poll, delays.count - 1)])
    }

    /// Polls up to `polls` times. Runs on the caller's actor, so the checks can touch its state.
    public static func wait(
        isolation: isolated (any Actor)? = #isolation,
        polls: Int = delays.count,
        pause: @Sendable (Int) async -> Void,
        isDone: () async throws(APIError) -> Bool,
        isIdle: () async throws(APIError) -> Bool
    ) async throws(APIError) -> Result {
        for poll in 0..<polls {
            await pause(poll)
            if try await isDone() { return .done }
            // The last job may have finished between the two checks: look once more.
            if try await isIdle() { return try await isDone() ? .done : .queueIdle }
        }
        return .gaveUp
    }
}
