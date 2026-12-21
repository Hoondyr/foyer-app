import Citadel
import Core
import CryptoKit
import Foundation
import NIOCore
import NIOSSH
import SSHCore
import SharedUI
import TerminalUI

/// An SSH server as a terminal: Citadel connects with the host's key from the SSH Keys list,
/// checks the host key against `HostKeyTrust`, then opens a PTY.
struct SSHTransport: TerminalTransport {
    let instance: ServiceInstance
    /// The address to use, asked at each connect: the active route (the fallback when away),
    /// so Reconnect after a network change dials the right one.
    let address: @Sendable @MainActor () -> URL
    /// Typed into the shell once it's ready (a temporary terminal for `sudo`).
    /// Only on the first connect: a reconnect after a reboot must never reboot again.
    var command: String? = nil
    /// A tmux session to attach to: attached again on every connect, so a reconnect lands
    /// back in it. Its own key, so the Terminal tile counts it once, as a server session.
    var tmux: String? = nil
    let commandSent = Flag()

    var key: String { tmux.map { "\(Self.key(for: instance)).tmux.\($0)" } ?? Self.key(for: instance) }

    func withoutCommand() -> any TerminalTransport {
        SSHTransport(instance: instance, address: address)
    }
    static func key(for instance: ServiceInstance) -> String { "ssh.\(instance.id.uuidString)" }
    var title: String { tmux.map { "\($0) (tmux)" } ?? instance.name }

    var asksBeforeClosing: Bool { command != nil && tmux == nil }
    var relatedTitle: String? { "tmux" }
    var remoteCloseTitle: String? { tmux == nil ? nil : "Close tmux Session" }

    /// The server's tmux sessions, then New tmux Session; nothing when tmux isn't installed.
    func related() async -> [TerminalChoice] {
        let client = SSHCommandClient(instance: instance, address: address)
        let output = try? await client.run(Tmux.listWithCheckCommand)
        await client.close()
        guard let output, !output.contains("@@none") else { return [] }
        let running = Tmux.parse(output)
        await TmuxStore.shared.set(running, for: instance.id)
        var choices = running.map { session in
            TerminalChoice(id: session.name, title: session.name, systemImage: "rectangle.split.3x1",
                           transport: SSHTransport(instance: instance, address: address, tmux: session.name))
        }
        let name = Tmux.nextName(existing: running.map(\.name))
        choices.append(TerminalChoice(id: "new", title: "New tmux Session", systemImage: "plus.rectangle.on.rectangle",
                                      transport: SSHTransport(instance: instance, address: address, tmux: name)))
        return choices
    }

    func closeRemote() async throws {
        guard let tmux else { return }
        let client = SSHCommandClient(instance: instance, address: address)
        defer { Task { await client.close() } }
        _ = try await client.run(Tmux.closeCommand(tmux), dropOnError: false)
        await TmuxStore.shared.refresh(instance: instance, address: address)
    }
    var host: String { SSHAddress.parts(of: instance.baseURL)?.host ?? instance.name }

    enum Failure: Error {
        case noKey, badAddress, hostKeyRefused, rsaRefused
        /// tmux refused, with what it said.
        case tmux(String)
    }

    var renameTitle: String? { tmux == nil ? nil : "Rename tmux Session" }
    var offersLeaveWithoutClosing: Bool { tmux == nil }
    var currentName: String { tmux ?? title }
    func isValidName(_ name: String) -> Bool { Tmux.isValidName(name) }

    /// Renames the tmux session on the server; the terminal then reconnects under the new name.
    func renamed(to name: String) async throws -> any TerminalTransport {
        guard let tmux else { throw RenameUnsupported() }
        let client = SSHCommandClient(instance: instance, address: address)
        defer { Task { await client.close() } }
        let output: String
        do {
            output = try await client.run(Tmux.renameCommand(tmux, to: name) + " 2>&1; echo \"@@exit $?\"", dropOnError: false)
        } catch {
            throw Failure.tmux(SSHCommandClient.message(for: error, instance: instance))
        }
        let lines = output.split(whereSeparator: \.isNewline).map(String.init)
        guard lines.last == "@@exit 0" else {
            throw Failure.tmux(lines.filter { !$0.hasPrefix("@@exit") }.joined(separator: " "))
        }
        await TmuxStore.shared.refresh(instance: instance, address: address)
        return SSHTransport(instance: instance, address: address, tmux: name)
    }

    func run(size: TerminalSize, input: AsyncStream<TerminalInput>, events: TerminalEvents) async throws {
        guard let parts = SSHAddress.parts(of: await address()) else { throw Failure.badAddress }
        let privateKey = try Self.privateKey(for: instance)
        let method = try Self.authentication(username: parts.username, key: privateKey)
        let isRSA = (try? SSHKeyCrypto.privateKey(pem: privateKey.pem, passphrase: privateKey.passphrase).kind) == .rsa
        let validator = HostKeyValidator(host: parts.host, port: parts.port, ask: events.askHostKey)
        var settings = SSHClientSettings(host: parts.host, port: parts.port, authenticationMethod: { method.value },
                                         hostKeyValidator: .custom(validator))
        settings.connectTimeout = .seconds(15)
        let client = try await SSHClient.connect(to: settings)
        let request = SSHChannelRequestEvent.PseudoTerminalRequest(
            wantReply: true, term: "xterm-256color",
            terminalCharacterWidth: max(size.cols, 20), terminalRowHeight: max(size.rows, 5),
            terminalPixelWidth: 0, terminalPixelHeight: 0, terminalModes: SSHTerminalModes([:])
        )
        // Set once the host closed the shell (exit, Ctrl-D): what Citadel throws after that is
        // a normal end, not a failure.
        let shellEnded = Flag()
        do {
            try await client.withPTY(request) { inbound, outbound in
                await events.ready()
                let writer = Unchecked(outbound)
                if let tmux {
                    try await writer.value.write(ByteBuffer(string: Tmux.attachCommand(tmux) + "\n"))
                } else if let command, commandSent.takeFirst() {
                    try await writer.value.write(ByteBuffer(string: command + "\n"))
                }
                let output = Unchecked(inbound)
                try await withThrowingTaskGroup(of: Void.self) { group in
                    group.addTask {
                        for await event in input {
                            switch event {
                            case let .bytes(bytes):
                                try await writer.value.write(ByteBuffer(bytes: bytes))
                            case let .resize(cols, rows):
                                try await writer.value.changeSize(cols: cols, rows: rows, pixelWidth: 0, pixelHeight: 0)
                            }
                        }
                    }
                    group.addTask {
                        do {
                            for try await chunk in output.value {
                                switch chunk {
                                case let .stdout(buffer), let .stderr(buffer):
                                    await events.output(Array(buffer.readableBytesView))
                                }
                            }
                        } catch is SSHClient.CommandFailed {
                            // The shell exited with a non-zero status: still a normal end.
                        }
                        shellEnded.set()
                    }
                    // Either side ending (the shell exited, or the session closed here) ends both.
                    _ = try await group.next()
                    group.cancelAll()
                }
            }
        } catch {
            try? await client.close()
            if shellEnded.isSet, error is ChannelError || error is SSHClient.CommandFailed { return }
            throw isRSA && Self.isAuthenticationFailure(error) ? Failure.rsaRefused : error
        }
        try? await client.close()
    }

    /// The host's key from the SSH Keys list, as picked in its server form.
    static func privateKey(for instance: ServiceInstance) throws(Failure) -> SSHPrivateKey {
        let secrets = KeychainStore()
        guard let saved = try? secrets.secret(for: instance.id.uuidString), let keyID = UUID(uuidString: saved),
              let privateKey = SSHKeyStore(secrets: secrets).privateKey(for: keyID) else { throw .noKey }
        return privateKey
    }

    static func isAuthenticationFailure(_ error: any Error) -> Bool {
        if case SSHClientError.allAuthenticationOptionsFailed = error { return true }
        return String(describing: error).contains("allAuthenticationOptionsFailed")
    }

    func message(for error: any Error) -> String {
        switch error {
        case Failure.noKey: return "This host has no SSH key. Pick one in its server settings."
        case Failure.badAddress: return "This host's address isn't valid."
        case Failure.hostKeyRefused: return "Host key not accepted"
        case let Failure.tmux(said): return said.isEmpty ? "tmux refused" : said
        case Failure.rsaRefused:
            return "The server didn't accept the RSA key. Newer servers refuse RSA sign-ins from Foyer's SSH library. Use an Ed25519 key (Generate Key)."
        case let error as SSHKeyCrypto.KeyError: return error.message
        case SSHClientError.allAuthenticationOptionsFailed:
            return "The server didn't accept the key. Paste the key's install command on the server first."
        default:
            let text = String(describing: error)
            if text.contains("allAuthenticationOptionsFailed") || text.lowercased().contains("authentication") {
                return "The server didn't accept the key. Paste the key's install command on the server first."
            }
            if text.contains("hostKeyRefused") { return "Host key not accepted" }
            if text.contains("connectTimeout") || text.contains("timedOut") || text.contains("Timeout") {
                return "Can't reach \(host): no answer"
            }
            if text.contains("connectionRefused") || text.contains("Connection refused") {
                return "Can't reach \(host): connection refused"
            }
            return "Can't connect to \(host): \(error.localizedDescription)"
        }
    }

    /// The sign-in for a saved key; a wrong passphrase says so.
    static func authentication(username: String, key: SSHPrivateKey) throws(SSHKeyCrypto.KeyError) -> Unchecked<SSHAuthenticationMethod> {
        let decryptionKey = key.passphrase.flatMap { $0.isEmpty ? nil : Data($0.utf8) }
        let pem = SSHKeyCrypto.readable(key.pem)
        let kind = try SSHKeyCrypto.privateKey(pem: pem, passphrase: key.passphrase).kind
        do {
            switch kind {
            case .ed25519:
                return Unchecked(.ed25519(username: username, privateKey: try Curve25519.Signing.PrivateKey(sshEd25519: pem, decryptionKey: decryptionKey)))
            case .rsa:
                return Unchecked(.rsa(username: username, privateKey: try Insecure.RSA.PrivateKey(sshRsa: pem, decryptionKey: decryptionKey)))
            }
        } catch {
            throw SSHKeyCrypto.map(error, hadPassphrase: decryptionKey != nil)
        }
    }
}

/// A flag set from one task and read after the others finished.
final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() { lock.withLock { value = true } }
    var isSet: Bool { lock.withLock { value } }
    /// True only for the first caller.
    func takeFirst() -> Bool {
        lock.withLock {
            defer { value = true }
            return !value
        }
    }
}

/// Citadel and NIO SSH types that aren't marked Sendable, handed between tasks that use them
/// one at a time.
struct Unchecked<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}

/// The SHA-256 fingerprint OpenSSH shows for a key: `SHA256:` and unpadded base64.
enum HostKeyFingerprint {
    static func sha256(_ key: NIOSSHPublicKey) -> String {
        let line = String(openSSHPublicKey: key)
        let blob = line.split(separator: " ").dropFirst().first.flatMap { Data(base64Encoded: String($0)) } ?? Data(line.utf8)
        let digest = Data(SHA256.hash(data: blob)).base64EncodedString()
        return "SHA256:" + digest.replacingOccurrences(of: "=", with: "")
    }
}

/// Trust on first connect: a known key connects; an unknown or changed key waits for the
/// user's answer on the terminal screen, and is saved only when they accept it.
final class HostKeyValidator: NIOSSHClientServerAuthenticationDelegate, @unchecked Sendable {
    let host: String
    let port: Int
    let ask: @Sendable (HostKeyQuestion) async -> Bool

    init(host: String, port: Int, ask: @escaping @Sendable (HostKeyQuestion) async -> Bool) {
        self.host = host
        self.port = port
        self.ask = ask
    }

    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        let fingerprint = HostKeyFingerprint.sha256(hostKey)
        let trust = HostKeyTrust()
        let previous: String?
        switch trust.check(host: host, port: port, fingerprint: fingerprint) {
        case .trusted:
            validationCompletePromise.succeed(())
            return
        case .unknown:
            previous = nil
        case let .changed(old):
            previous = old
        }
        let question = HostKeyQuestion(host: host, port: port, fingerprint: fingerprint, previous: previous)
        let host = host, port = port, ask = ask
        Task {
            if await ask(question) {
                HostKeyTrust().accept(host: host, port: port, fingerprint: fingerprint)
                validationCompletePromise.succeed(())
            } else {
                validationCompletePromise.fail(SSHTransport.Failure.hostKeyRefused)
            }
        }
    }
}
