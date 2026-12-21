import Citadel
import Core
import Foundation
import NIOCore
import SSHCore

/// Live CPU, RAM and temperature over SSH: one quiet connection per host that
/// runs `LiveStats.command` every 3 seconds while Home reads the stream. It never
/// asks about a host key (only keys already trusted in the terminal are accepted), so an
/// untrusted host simply keeps Beszel's numbers.
enum SSHLiveMetrics {
    static let interval: Duration = .seconds(3)
    static let retry: Duration = .seconds(15)
    static let readLimit: Duration = .seconds(8)

    /// Retrying can't fix these, and a login every 15 s would trip fail2ban; the next visit to
    /// Home tries again.
    static func isFatal(_ error: any Error) -> Bool {
        error is SSHTransport.Failure || SSHTransport.isAuthenticationFailure(error)
            || String(describing: error).contains("hostKeyRefused")
    }

    static func stream(instance: ServiceInstance, address: @escaping @Sendable @MainActor () -> URL) -> AsyncStream<LiveReading> {
        AsyncStream { continuation in
            let task = Task.detached {
                await LiveLoop.run(retry: retry, isFatal: isFatal, failed: {
                    // Back to Beszel's numbers until the next try.
                    continuation.yield(LiveReading())
                }) {
                    try await read(instance: instance, address: address, into: continuation)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func read(instance: ServiceInstance, address: @escaping @Sendable @MainActor () -> URL,
                             into continuation: AsyncStream<LiveReading>.Continuation) async throws {
        guard let parts = SSHAddress.parts(of: await address()) else { throw SSHTransport.Failure.badAddress }
        let key = try SSHTransport.privateKey(for: instance)
        let method = try SSHTransport.authentication(username: parts.username, key: key)
        let validator = HostKeyValidator(host: parts.host, port: parts.port, ask: { _ in false })
        var settings = SSHClientSettings(host: parts.host, port: parts.port, authenticationMethod: { method.value },
                                         hostKeyValidator: .custom(validator))
        settings.connectTimeout = .seconds(10)
        let client = try await SSHClient.connect(to: settings)
        nonisolated(unsafe) let shared = client
        var previous: LiveSample?
        do {
            while !Task.isCancelled {
                // A dead connection never errors, so each read gets a limit.
                let output = try await LiveLoop.withTimeout(readLimit) {
                    try await shared.executeCommand(POSIXShell.command(LiveStats.command), maxResponseSize: 64 * 1024)
                }
                if let sample = LiveStats.parse(String(buffer: output)) {
                    continuation.yield(LiveStats.reading(previous: previous, current: sample))
                    previous = sample
                }
                try await Task.sleep(for: interval)
            }
        } catch {
            try? await client.close()
            throw error
        }
        try? await client.close()
    }
}
