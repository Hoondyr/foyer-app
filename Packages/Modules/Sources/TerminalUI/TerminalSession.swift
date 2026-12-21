import Foundation
import Observation
import SSHCore
import SwiftTerm
import UIKit

/// Keys and window sizes going to the host.
public enum TerminalInput: Sendable {
    case bytes([UInt8])
    case resize(cols: Int, rows: Int)
}

/// The terminal's size in characters.
public struct TerminalSize: Hashable, Sendable {
    public let cols: Int
    public let rows: Int
}

/// A host key the user has to accept before connecting.
public struct HostKeyQuestion: Identifiable, Hashable, Sendable {
    public let host: String
    public let port: Int
    public let fingerprint: String
    /// The fingerprint accepted before, when the key changed.
    public let previous: String?

    public var id: String { "\(host):\(port) \(fingerprint)" }

    public init(host: String, port: Int, fingerprint: String, previous: String?) {
        self.host = host
        self.port = port
        self.fingerprint = fingerprint
        self.previous = previous
    }
}

/// How a transport talks back to its session.
public struct TerminalEvents: Sendable {
    public let ready: @Sendable () async -> Void
    public let output: @Sendable ([UInt8]) async -> Void
    /// Waits for the user to accept or refuse a host key.
    public let askHostKey: @Sendable (HostKeyQuestion) async -> Bool
}

/// What a terminal session talks to: an SSH host, or a console in a container.
public protocol TerminalTransport: Sendable {
    /// Sessions with the same key are the same place (the Terminal tile reopens the last one).
    var key: String { get }
    var title: String { get }
    var host: String { get }
    /// Connects and runs until the connection ends. Reads `input` until it finishes, which
    /// also closes the connection.
    func run(size: TerminalSize, input: AsyncStream<TerminalInput>, events: TerminalEvents) async throws
    /// What to show when `run` failed.
    func message(for error: any Error) -> String
    /// The same place without a startup command, for New Session in a terminal that was opened
    /// to run one (a second Reboot must never be typed by accident).
    func withoutCommand() -> any TerminalTransport
    /// Sessions of a related kind this place offers in the More menu (SSH: the server's tmux
    /// sessions, then New tmux Session), under `relatedTitle`.
    var relatedTitle: String? { get }
    func related() async -> [TerminalChoice]
    /// A close that ends something on the server too (Close tmux Session), asked first.
    var remoteCloseTitle: String? { get }
    func closeRemote() async throws
    /// Back asks first while connected (a terminal running Upgrade All or a reboot).
    var asksBeforeClosing: Bool { get }
    /// The More menu offers Leave Without Closing. Not for tmux: leaving it running is already
    /// what Back does.
    var offersLeaveWithoutClosing: Bool { get }
    /// Renames what this terminal is attached to on the server (Rename tmux Session): the
    /// menu item's title, whether a new name is allowed, and the transport for the new name.
    var renameTitle: String? { get }
    /// The current name, filled in when renaming.
    var currentName: String { get }
    func isValidName(_ name: String) -> Bool
    func renamed(to name: String) async throws -> any TerminalTransport
}

/// A transport that has nothing to rename.
public struct RenameUnsupported: Error {
    public init() {}
}

extension TerminalTransport {
    public func withoutCommand() -> any TerminalTransport { self }
    public var relatedTitle: String? { nil }
    public func related() async -> [TerminalChoice] { [] }
    public var remoteCloseTitle: String? { nil }
    public func closeRemote() async throws {}
    public var asksBeforeClosing: Bool { false }
    public var renameTitle: String? { nil }
    public var offersLeaveWithoutClosing: Bool { true }
    public var currentName: String { title }
    public func isValidName(_ name: String) -> Bool { !name.trimmingCharacters(in: .whitespaces).isEmpty }
    public func renamed(to name: String) async throws -> any TerminalTransport { throw RenameUnsupported() }
}

/// A session the More menu offers (a tmux session on the server).
public struct TerminalChoice: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let systemImage: String
    public let transport: any TerminalTransport

    public init(id: String, title: String, systemImage: String, transport: any TerminalTransport) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.transport = transport
    }
}

/// One open terminal: its SwiftTerm view (kept, so switching sessions keeps the scrollback),
/// its connection, and the key bar's Ctrl.
@MainActor
@Observable
public final class TerminalSession: Identifiable {
    public let id: UUID
    public let key: String
    public let title: String
    public let host: String
    public private(set) var state: SessionState = .connecting
    /// A host key waiting for the user's answer.
    public private(set) var question: HostKeyQuestion?
    /// Ctrl on the key bar is on.
    public private(set) var ctrl = false
    /// The terminal's text size in points (pinch or More › Text Size).
    public private(set) var fontSize: CGFloat = TerminalSession.savedFontSize

    public let view: TerminalView
    public let transport: any TerminalTransport
    @ObservationIgnored private var keyBar = KeyBarState()
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var input: AsyncStream<TerminalInput>.Continuation?
    @ObservationIgnored private var answer: CheckedContinuation<Bool, Never>?
    private let list: SessionList
    @ObservationIgnored private var delegateProxy: DelegateProxy?
    /// Bumped by every connect and stop, so a connection that was replaced can't change the
    /// state, feed the screen or ask about a host key any more.
    @ObservationIgnored private var generation = 0

    static let fontSizeKey = "terminal.fontSize"
    static var savedFontSize: CGFloat {
        let saved = UserDefaults.standard.double(forKey: fontSizeKey)
        return saved > 0 ? saved : 12
    }

    init(transport: any TerminalTransport, list: SessionList, id: UUID = UUID()) {
        self.id = id
        self.key = transport.key
        self.title = transport.title
        self.host = transport.host
        self.transport = transport
        self.list = list
        view = TerminalView(frame: CGRect(x: 0, y: 0, width: 390, height: 600),
                            font: UIFont.monospacedSystemFont(ofSize: Self.savedFontSize, weight: .regular))
        let proxy = DelegateProxy(session: self)
        delegateProxy = proxy
        view.terminalDelegate = proxy
        view.inputAccessoryView = KeyBarAccessory(session: self)
    }

    public var isConnected: Bool { state == .connected }

    /// Connects, or connects again after a disconnect.
    public func connect() {
        stopConnection()
        let current = generation
        let (stream, continuation) = AsyncStream<TerminalInput>.makeStream()
        input = continuation
        setState(.connecting)
        let dimensions = view.terminalDimensions
        let size = TerminalSize(cols: dimensions.cols, rows: dimensions.rows)
        let transport = transport
        let events = TerminalEvents(
            ready: { [weak self] in await self?.ready(current) },
            output: { [weak self] bytes in await self?.feed(bytes, current) },
            askHostKey: { [weak self] question in await self?.ask(question, current) ?? false }
        )
        task = Task { [weak self] in
            do {
                try await transport.run(size: size, input: stream, events: events)
                self?.ended(nil, current)
            } catch is CancellationError {
                // Closed or suspended here; the state is already set.
            } catch {
                self?.ended(transport.message(for: error), current)
            }
        }
    }

    /// The app went to the background: iOS drops the connection soon anyway.
    public func suspend() {
        guard !isDisconnected else { return }
        stopConnection()
        setState(.disconnected("Disconnected while Foyer was in the background"))
    }

    /// Closes the connection; the session list forgets it.
    func shutDown() {
        stopConnection()
    }

    public var isDisconnected: Bool {
        if case .disconnected = state { return true }
        return false
    }

    /// The user's answer to the host key question.
    public func answerHostKey(trust: Bool) {
        question = nil
        answer?.resume(returning: trust)
        answer = nil
    }

    /// A key on the key bar.
    public func press(_ key: KeyBarKey) {
        let applicationCursor = view.terminalInputStateSnapshot()?.applicationCursor ?? false
        let bytes = keyBar.press(key, applicationCursor: applicationCursor)
        ctrl = keyBar.ctrl
        if !bytes.isEmpty { write(bytes) }
    }

    public func changeFontSize(by scale: CGFloat) {
        let size = min(28, max(7, view.font.pointSize * scale))
        guard abs(size - view.font.pointSize) >= 0.5 else { return }
        setFontSize(size)
    }

    /// Sets the text size (7 to 28 points) and keeps it for every terminal.
    public func setFontSize(_ size: CGFloat) {
        let size = min(28, max(7, size)).rounded()
        view.font = UIFont.monospacedSystemFont(ofSize: size, weight: .regular)
        fontSize = size
        UserDefaults.standard.set(Double(size), forKey: Self.fontSizeKey)
    }

    // MARK: From the terminal view

    func typed(_ data: ArraySlice<UInt8>) {
        let bytes = keyBar.apply(Array(data))
        if ctrl != keyBar.ctrl {
            ctrl = keyBar.ctrl
            (view.inputAccessoryView as? KeyBarAccessory)?.refresh()
        }
        write(bytes)
    }

    func resized(cols: Int, rows: Int) {
        input?.yield(.resize(cols: cols, rows: rows))
    }

    // MARK: Connection

    private func write(_ bytes: [UInt8]) {
        guard isConnected else { return }
        input?.yield(.bytes(bytes))
    }

    private func feed(_ bytes: [UInt8], _ connection: Int) {
        guard connection == generation else { return }
        view.feed(byteArray: bytes[...])
    }

    private func ready(_ connection: Int) {
        guard connection == generation else { return }
        setState(.connected)
    }

    private func setState(_ state: SessionState) {
        self.state = state
        list.setState(state, for: id)
    }

    private func ended(_ reason: String?, _ connection: Int) {
        guard connection == generation, !isDisconnected else { return }
        answerHostKey(trust: false)
        input?.finish()
        input = nil
        setState(.disconnected(reason))
    }

    private func ask(_ question: HostKeyQuestion, _ connection: Int) async -> Bool {
        guard connection == generation else { return false }
        answer?.resume(returning: false)
        self.question = question
        return await withCheckedContinuation { answer = $0 }
    }

    private func stopConnection() {
        generation += 1
        answerHostKey(trust: false)
        input?.finish()
        input = nil
        task?.cancel()
        task = nil
    }
}

/// SwiftTerm keeps its delegate weakly; this forwards to the session.
@MainActor
private final class DelegateProxy: TerminalViewDelegate {
    weak var session: TerminalSession?

    init(session: TerminalSession) { self.session = session }

    func send(source: TerminalView, data: ArraySlice<UInt8>) { session?.typed(data) }
    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) { session?.resized(cols: newCols, rows: newRows) }
    func setTerminalTitle(source: TerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func scrolled(source: TerminalView, position: Double) {}
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
    func clipboardCopy(source: TerminalView, content: Data) {
        if let text = String(data: content, encoding: .utf8) { UIPasteboard.general.string = text }
    }
}

/// The open terminal sessions, kept alive while the user moves around the app.
@MainActor
@Observable
public final class TerminalSessions {
    public static let shared = TerminalSessions(list: .shared)
    public let list: SessionList
    public private(set) var sessions: [TerminalSession] = []

    public init(list: SessionList) {
        self.list = list
    }

    /// A new session, connecting.
    @discardableResult
    public func open(_ transport: any TerminalTransport, shown: Bool = false) -> TerminalSession {
        let session = TerminalSession(transport: transport, list: list)
        // Marked on screen before it's listed, so the tile never counts it on the way in.
        if shown { self.shown = session.id }
        list.open(title: session.title, host: session.host, key: session.key, id: session.id)
        sessions.append(session)
        session.connect()
        return session
    }

    /// The last session opened for this place, or a new one.
    public func reopen(_ transport: any TerminalTransport, shown: Bool = false) -> TerminalSession {
        if let existing = sessions.last(where: { $0.key == transport.key }) {
            if shown { self.shown = existing.id }
            return existing
        }
        return open(transport, shown: shown)
    }

    public func close(_ session: TerminalSession) {
        session.shutDown()
        sessions.removeAll { $0.id == session.id }
        list.close(session.id)
    }

    /// The session on screen now, set by the terminal screen; the tile's count leaves it out.
    public var shown: UUID?

    /// Sessions open for one place and not on screen, for its Terminal tile.
    public func count(forKey key: String) -> Int { list.count(forKey: key, excluding: shown) }

    /// Closes one session by its id (the Terminal tile's Close menu).
    public func close(id: UUID) {
        if let session = sessions.first(where: { $0.id == id }) { close(session) }
    }

    /// Closes every session open for one place (Close Sessions on its Terminal tile).
    public func closeAll(forKey key: String) {
        let ids = list.ids(forKey: key)
        for session in sessions where ids.contains(session.id) { close(session) }
    }

    @ObservationIgnored private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    @ObservationIgnored private var liveBeforeBackground: [UUID] = []

    /// The app went to the background: keep the connections while iOS gives Foyer time
    /// (about half a minute), then close them.
    public func enteredBackground() {
        liveBeforeBackground = list.live()
        guard !liveBeforeBackground.isEmpty, backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Terminal sessions") { [weak self] in
            MainActor.assumeIsolated {
                self?.suspendAll()
                self?.endBackgroundTime()
            }
        }
    }

    /// The app is back: sessions that were live before and dropped since connect again.
    public func becameActive() {
        endBackgroundTime()
        let ids = list.toReconnect(liveBeforeBackground)
        liveBeforeBackground = []
        for session in sessions where ids.contains(session.id) { session.connect() }
    }

    private func endBackgroundTime() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    /// iOS is about to stop Foyer in the background: close the connections cleanly.
    public func suspendAll() {
        for session in sessions { session.suspend() }
        list.markAllDisconnected()
    }
}
