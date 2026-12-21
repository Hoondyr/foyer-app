import Foundation
#if canImport(Network)
import Network
#endif

/// Whether something accepts a TCP connection at a URL's host and port (SSH's reachability check).
public enum TCPProbe {
    public static func check(_ url: URL, defaultPort: Int = 22, timeout: Duration) async -> ProbeResult {
        guard let host = url.host(), !host.isEmpty else { return ProbeResult(answered: false, detail: "No host in the address") }
        let port = url.port ?? defaultPort
        #if canImport(Network)
        guard let endpointPort = NWEndpoint.Port(rawValue: UInt16(clamping: port)) else {
            return ProbeResult(answered: false, detail: "Port \(port) isn't valid")
        }
        let started = Date()
        let connection = NWConnection(host: NWEndpoint.Host(host), port: endpointPort, using: .tcp)
        let outcome = Outcome()
        let answered: Bool = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                outcome.set(continuation)
                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready: outcome.finish(true)
                    case .failed, .cancelled: outcome.finish(false)
                    case .waiting: outcome.finish(false)
                    default: break
                    }
                }
                connection.start(queue: .global())
                Task {
                    try? await Task.sleep(for: timeout)
                    outcome.finish(false)
                }
            }
        } onCancel: {
            outcome.finish(false)
        }
        connection.cancel()
        let seconds = String(format: "%.1f s", Date().timeIntervalSince(started))
        return answered
            ? ProbeResult(answered: true, detail: "Port \(port) answered in \(seconds)")
            : ProbeResult(answered: false, detail: "Port \(port) didn't answer after \(seconds)")
        #else
        return ProbeResult(answered: false, detail: "TCP checks need Apple's Network framework")
        #endif
    }

    /// Resumes the continuation once, whichever of ready, failure or timeout comes first.
    private final class Outcome: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Bool, Never>?
        private var result: Bool?

        func set(_ continuation: CheckedContinuation<Bool, Never>) {
            lock.withLock {
                if let result { continuation.resume(returning: result) } else { self.continuation = continuation }
            }
        }

        func finish(_ value: Bool) {
            lock.withLock {
                guard result == nil else { return }
                result = value
                continuation?.resume(returning: value)
                continuation = nil
            }
        }
    }
}
