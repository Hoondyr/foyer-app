import Citadel
import Core
import Foundation
import NIOCore
import SSHCore

/// A quiet SSH connection for the server tools: connects on first use, runs
/// commands, and reconnects after any error. Like the live numbers it never asks about a host
/// key; the terminal does that.
actor SSHCommandClient {
    private let instance: ServiceInstance
    private let address: @Sendable @MainActor () -> URL
    private var client: SSHClient?
    /// A connect in flight, shared, so two runs starting together make one connection.
    private var connecting: Task<Unchecked<SSHClient>, any Error>?
    /// Set by `close()`: later runs fail instead of opening a connection nobody will close.
    private var closed = false

    init(instance: ServiceInstance, address: @escaping @Sendable @MainActor () -> URL) {
        self.instance = instance
        self.address = address
    }

    /// The command's output (stdout and stderr), within `limit` (a package check can take a while).
    /// Run by `sh` whatever the login shell is (fish refuses the tools' POSIX scripts).
    /// `dropOnError: false` for one-off actions (a kill), so their failure doesn't take the
    /// connection away from the screen's refresh.
    func run(_ command: String, limit: Duration = .seconds(8), dropOnError: Bool = true) async throws -> String {
        let connected = try await connected()
        nonisolated(unsafe) let shared = connected.value
        do {
            let output = try await LiveLoop.withTimeout(limit) {
                try await shared.executeCommand(POSIXShell.command(command), maxResponseSize: 4 * 1024 * 1024, mergeStreams: true)
            }
            return String(buffer: output)
        } catch {
            if dropOnError { await drop() }
            throw error
        }
    }

    /// A command that keeps printing (`journalctl -f`), as batches of complete lines while they
    /// arrive. Ends with the command; stopping the iteration stops reading.
    nonisolated func lines(_ command: String) -> AsyncThrowingStream<[String], any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await self.stream(command) { _ = continuation.yield($0) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// What a snippet's run sends back: output as it arrives, then how it ended.
    enum Chunk: Sendable {
        case bytes([UInt8])
        case exit(Int)
    }

    /// A command's stdout and stderr as they arrive, then its exit code. A snippet is the
    /// user's own command, so it runs in their login shell, not under `sh`. A non-zero exit is not
    /// an error (Citadel throws `CommandFailed` for it; that becomes `.exit(code)`). Stopping
    /// the iteration stops reading.
    nonisolated func output(_ command: String) -> AsyncThrowingStream<Chunk, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let code = try await self.streamOutput(command) { _ = continuation.yield(.bytes($0)) }
                    continuation.yield(.exit(code))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func streamOutput(_ command: String, bytes: @escaping @Sendable ([UInt8]) -> Void) async throws -> Int {
        let connected = try await connected()
        do {
            return try await Self.streamOutput(connected, command: command, bytes: bytes)
        } catch {
            await drop()
            throw error
        }
    }

    private nonisolated static func streamOutput(_ box: Unchecked<SSHClient>, command: String,
                                                 bytes: @escaping @Sendable ([UInt8]) -> Void) async throws -> Int {
        let output = try await box.value.executeCommandStream(command)
        do {
            for try await chunk in output {
                switch chunk {
                case let .stdout(buffer), let .stderr(buffer):
                    bytes(Array(buffer.readableBytesView))
                }
            }
            return 0
        } catch let failed as SSHClient.CommandFailed {
            return failed.exitCode
        }
    }

    private func stream(_ command: String, lines: @escaping @Sendable ([String]) -> Void) async throws {
        let connected = try await connected()
        do {
            try await Self.stream(connected, command: command, lines: lines)
        } catch {
            await drop()
            throw error
        }
    }

    private nonisolated static func stream(_ box: Unchecked<SSHClient>, command: String,
                                           lines: @escaping @Sendable ([String]) -> Void) async throws {
        let output = try await box.value.executeCommandStream(POSIXShell.command(command))
        var pending: [UInt8] = []
        for try await chunk in output {
            guard case let .stdout(buffer) = chunk else { continue }
            pending.append(contentsOf: buffer.readableBytesView)
            var complete: [String] = []
            while let newline = pending.firstIndex(of: 10) {
                complete.append(String(decoding: pending[..<newline], as: UTF8.self))
                pending.removeSubrange(...newline)
            }
            if !complete.isEmpty { lines(complete) }
        }
    }

    func close() async {
        closed = true
        await drop()
    }

    /// Lets go of the connection; the next run connects again.
    private func drop() async {
        connecting = nil
        guard let old = client else { return }
        client = nil
        // The actor no longer holds it, so handing it over is safe.
        await Self.shutDown(Unchecked(old))
    }

    private nonisolated static func shutDown(_ box: Unchecked<SSHClient>) async {
        try? await box.value.close()
    }

    private func connected() async throws -> Unchecked<SSHClient> {
        if closed { throw CancellationError() }
        if let client { return Unchecked(client) }
        if let connecting { return try await connecting.value }
        let instance = instance
        let address = address
        let task = Task<Unchecked<SSHClient>, any Error> {
            guard let parts = SSHAddress.parts(of: await address()) else { throw SSHTransport.Failure.badAddress }
            let key = try SSHTransport.privateKey(for: instance)
            let method = try SSHTransport.authentication(username: parts.username, key: key)
            let validator = HostKeyValidator(host: parts.host, port: parts.port, ask: { _ in false })
            var settings = SSHClientSettings(host: parts.host, port: parts.port, authenticationMethod: { method.value },
                                             hostKeyValidator: .custom(validator))
            settings.connectTimeout = .seconds(10)
            return Unchecked(try await SSHClient.connect(to: settings))
        }
        connecting = task
        do {
            let fresh = try await task.value
            connecting = nil
            if closed {
                await Self.shutDown(fresh)
                throw CancellationError()
            }
            client = fresh.value
            return fresh
        } catch {
            connecting = nil
            throw error
        }
    }

    /// What to show when a tool couldn't run.
    static func message(for error: any Error, instance: ServiceInstance) -> String {
        if case SSHTransport.Failure.hostKeyRefused = error { return "Open the Terminal once to trust this server's key." }
        if String(describing: error).contains("hostKeyRefused") { return "Open the Terminal once to trust this server's key." }
        if error is LiveTimeout { return "The server didn't answer in time." }
        return SSHTransport(instance: instance, address: { instance.baseURL }).message(for: error)
    }
}
