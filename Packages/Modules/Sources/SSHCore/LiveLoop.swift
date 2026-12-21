import Foundation

/// A read that took longer than its limit (a dead connection that never errors).
public struct LiveTimeout: Error, Equatable {
    public init() {}
}

/// The retry loop and per-read timeout behind the live numbers.
public enum LiveLoop {
    /// Runs `operation`, throwing `LiveTimeout` if it hasn't finished within `limit`.
    public static func withTimeout<T: Sendable>(_ limit: Duration,
                                                _ operation: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await operation() }
            group.addTask {
                try await Task.sleep(for: limit)
                throw LiveTimeout()
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw LiveTimeout() }
            return first
        }
    }

    /// Calls `attempt` until cancelled. After each failure it calls `failed`, then stops for good
    /// if `isFatal` says retrying can't help (a refused login, an untrusted host key), so a server's
    /// fail2ban never sees a login every 15 seconds; otherwise it waits `retry` and tries again.
    public static func run(retry: Duration,
                           isFatal: @Sendable (any Error) -> Bool,
                           failed: @Sendable () -> Void,
                           attempt: @Sendable () async throws -> Void) async {
        while !Task.isCancelled {
            do {
                try await attempt()
            } catch {
                failed()
                if isFatal(error) { return }
            }
            try? await Task.sleep(for: retry)
        }
    }
}
