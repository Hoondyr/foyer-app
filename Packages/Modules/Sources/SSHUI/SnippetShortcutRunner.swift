import Core
import Foundation
import Observation
import SSHCore
import SharedUI
import SwiftUI
import UIKit

/// A saved snippet as the Shortcuts picker shows it.
public struct SnippetShortcutChoice: Identifiable, Sendable {
    public let id: UUID
    public let name: String
    /// The group, and "Only on <host>" for a host-only snippet, joined with " · ".
    public let detail: String
}

/// An SSH host as the Shortcuts picker shows it.
public struct SnippetShortcutHost: Identifiable, Sendable {
    public let id: UUID
    public let name: String
    /// `user@host`.
    public let detail: String
}

/// What the app's Shortcuts actions call: the snippets and hosts to pick from, a run in the
/// background that hands back the output, and opening a snippet in a terminal.
@MainActor
public enum SnippetShortcutRunner {
    public static func snippets(outputOnly: Bool) -> [SnippetShortcutChoice] {
        let names = Dictionary(sshHosts().map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        return SnippetShortcuts.listed(SnippetStore().all(), outputOnly: outputOnly).map { snippet in
            let group = snippet.group.trimmingCharacters(in: .whitespacesAndNewlines)
            let only = snippet.host.map { "Only on \(names[$0] ?? "a removed host")" }
            let detail = [group, only ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
            return SnippetShortcutChoice(id: snippet.id, name: snippet.name, detail: detail)
        }
    }

    public static func hosts() -> [SnippetShortcutHost] {
        sshHosts().map { instance in
            let detail = SSHAddress.parts(of: instance.baseURL).map { "\($0.username)@\($0.host)" } ?? ""
            return SnippetShortcutHost(id: instance.id, name: instance.name, detail: detail)
        }
    }

    /// Throws what `run` would throw before connecting (no such snippet, a Terminal snippet, a
    /// locked phone, no host), so the action can ask for a host before its Live Activity starts.
    public static func check(snippet id: UUID, host picked: UUID?) throws(SnippetShortcutFailure) {
        _ = try prepare(snippet: id, host: picked)
    }

    /// Runs a Show Output snippet and returns its cleaned output. `progress` gets the Live
    /// Activity's subtitle (host, elapsed time, latest line) and the elapsed seconds every second. Tries the host's main
    /// address, then its fallback; never asks about a host key. Capped at 10 minutes.
    public nonisolated static func run(snippet id: UUID, host picked: UUID?, continueOnFailure: Bool,
                                       progress: @escaping @Sendable (_ line: String, _ seconds: Int) -> Void) async throws(SnippetShortcutFailure) -> String {
        let job = try await prepare(snippet: id, host: picked)
        let output = RunOutput()
        let started = ContinuousClock.now
        let name = job.instance.name
        let heartbeat = Task {
            while !Task.isCancelled {
                let elapsed = ContinuousClock.now - started
                progress(SnippetShortcuts.progressLine(host: name, elapsed: elapsed, output: output.text), Int(elapsed.components.seconds))
                try? await Task.sleep(for: .seconds(1))
            }
        }
        defer { heartbeat.cancel() }
        do {
            let code = try await LiveLoop.withTimeout(SnippetShortcuts.timeLimit) { try await SnippetShortcutRunner.attempt(job, output) }
            return try SnippetShortcuts.outcome(text: output.text, exit: code, continueOnFailure: continueOnFailure)
        } catch let failure as SnippetShortcutFailure {
            throw failure
        } catch is LiveTimeout {
            throw .timedOut(tail: SnippetShortcuts.tail(output.text))
        } catch is CancellationError {
            throw .stopped(tail: SnippetShortcuts.tail(output.text))
        } catch {
            throw .connection(SSHCommandClient.message(for: error, instance: job.instance))
        }
    }

    /// Opens the app's terminal on the snippet's host, typing its command (Open Snippet in Foyer).
    public static func openInTerminal(snippet id: UUID, host picked: UUID?) throws(SnippetShortcutFailure) {
        guard let snippet = SnippetStore().all().first(where: { $0.id == id }) else { throw .missingSnippet }
        let hostID = try SnippetShortcuts.host(for: snippet, picked: picked)
        guard let instance = sshHosts().first(where: { $0.id == hostID }) else { throw .missingHost }
        SnippetLaunches.shared.pending = SnippetLaunch(instance: instance, command: snippet.command)
    }

    private struct Job: Sendable {
        let command: String
        let instance: ServiceInstance
        let addresses: [URL]
    }

    private static func sshHosts() -> [ServiceInstance] {
        InstanceStore(defaults: .standard, secrets: KeychainStore()).instances(ofKind: SSHModule.kind.id).filter(\.isEnabled)
    }

    private static func prepare(snippet id: UUID, host picked: UUID?) throws(SnippetShortcutFailure) -> Job {
        guard let snippet = SnippetStore().all().first(where: { $0.id == id }) else { throw .missingSnippet }
        guard snippet.run == .output else { throw .terminalSnippet }
        // False once iOS has locked the files protected by the passcode.
        try SnippetShortcuts.checkLock(snippet, isUnlocked: UIApplication.shared.isProtectedDataAvailable)
        let hostID = try SnippetShortcuts.host(for: snippet, picked: picked)
        guard let instance = sshHosts().first(where: { $0.id == hostID }) else { throw .missingHost }
        // No live route from the background: the main address first, then the fallback.
        let addresses = SnippetShortcuts.addresses(active: nil, main: instance.baseURL, fallback: instance.fallbackURL)
        return Job(command: snippet.command, instance: instance, addresses: addresses)
    }

    /// One run, trying each address in turn while nothing has been printed yet. A host key
    /// refusal doesn't move on: the next address would be refused the same way.
    private nonisolated static func attempt(_ job: Job, _ output: RunOutput) async throws -> Int {
        var lastError: (any Error)?
        for url in job.addresses {
            let client = SSHCommandClient(instance: job.instance, address: { url })
            do {
                var code = 0
                for try await chunk in client.output(job.command) {
                    switch chunk {
                    case let .bytes(bytes): output.append(bytes)
                    case let .exit(status): code = status
                    }
                }
                await client.close()
                // A cancelled stream ends quietly; that is not a finished command.
                try Task.checkCancellation()
                return code
            } catch {
                await client.close()
                if error is CancellationError || Task.isCancelled { throw CancellationError() }
                if output.hasOutput || isHostKeyRefusal(error) {
                    throw SnippetShortcutFailure.connection(SSHCommandClient.message(for: error, instance: job.instance))
                }
                lastError = error
            }
        }
        throw SnippetShortcutFailure.connection(
            lastError.map { SSHCommandClient.message(for: $0, instance: job.instance) } ?? "This host's address isn't valid."
        )
    }

    private nonisolated static func isHostKeyRefusal(_ error: any Error) -> Bool {
        if case SSHTransport.Failure.hostKeyRefused = error { return true }
        return String(describing: error).contains("hostKeyRefused")
    }
}

/// A run's output, written by the reading loop and read by the heartbeat.
private final class RunOutput: @unchecked Sendable {
    private let lock = NSLock()
    private var value = SnippetOutput()
    private var received = false

    func append(_ bytes: [UInt8]) {
        lock.withLock {
            value.append(bytes)
            received = true
        }
    }

    var text: String { lock.withLock { value.text } }
    var hasOutput: Bool { lock.withLock { received } }
}

/// A terminal that Open Snippet in Foyer asked for.
public struct SnippetLaunch: Identifiable, Sendable {
    public let id = UUID()
    public let instance: ServiceInstance
    public let command: String
}

/// The terminal waiting to be shown; the SSH app overlay presents it.
@MainActor
@Observable
public final class SnippetLaunches {
    public static let shared = SnippetLaunches()
    public var pending: SnippetLaunch?
}

/// Shows a terminal that Shortcuts opened, full screen over whatever tab is showing. The
/// terminal's own Back closes it (and the session). Draws nothing otherwise.
struct SnippetLaunchPresenter: View {
    var body: some View {
        let launches = SnippetLaunches.shared
        Color.clear
            .frame(width: 0, height: 0)
            .fullScreenCover(item: Binding(get: { launches.pending }, set: { launches.pending = $0 })) { launch in
                NavigationStack {
                    SSHScreens.commandTerminal(instance: launch.instance, command: launch.command)
                }
            }
    }
}
