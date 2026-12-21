import Core
import Foundation

public enum CommandOutcome: Equatable, Sendable {
    /// `message` is the server's completion text, such as "Episode search completed. 1 reports downloaded."
    case finished(message: String?)
    case failed(String)
    case stillRunning
}

/// Polls a server command (such as a search) until it ends or the time limit passes.
public struct CommandTracker: Sendable {
    public let interval: Duration
    public let limit: Duration
    private let sleep: @Sendable (Duration) async throws -> Void

    public init(
        interval: Duration = .seconds(2),
        limit: Duration = .seconds(300),
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.interval = interval
        self.limit = limit
        self.sleep = sleep
    }

    public func wait(for id: Int, status: @Sendable (Int) async throws(APIError) -> CommandStatus) async -> CommandOutcome {
        var elapsed = Duration.zero
        while true {
            let current: CommandStatus
            do throws(APIError) {
                current = try await status(id)
            } catch {
                return .failed(error.userMessage)
            }
            switch current.state {
            case .completed:
                return .finished(message: current.message)
            case .failed, .aborted, .cancelled:
                return .failed(current.message ?? "Search failed")
            case .queued, .started, .unknown:
                break
            }
            if elapsed >= limit { return .stillRunning }
            do { try await sleep(interval) } catch { return .stillRunning }
            elapsed += interval
        }
    }
}

/// Runs RefreshMonitoredDownloads (the web UI's Queue refresh) and waits up to 10 seconds for it,
/// so the queue read after it is fresh from the download client. Failures are quiet.
public func refreshDownloadClients(
    start: @Sendable () async throws(APIError) -> Int?,
    status: @Sendable (Int) async throws(APIError) -> CommandStatus,
    tracker: CommandTracker = CommandTracker(interval: .milliseconds(500), limit: .seconds(10))
) async {
    let id: Int?
    do { id = try await start() } catch { return }
    guard let id else { return }
    _ = await tracker.wait(for: id, status: status)
}
