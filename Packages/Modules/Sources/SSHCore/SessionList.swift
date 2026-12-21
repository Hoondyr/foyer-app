import Foundation
import Observation

public enum SessionState: Hashable, Sendable {
    case connecting, connected
    /// With the reason, when there is one.
    case disconnected(String?)
}

public struct SessionInfo: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let title: String
    public let host: String
    /// The place the session belongs to, such as one SSH host (`TerminalTransport.key`).
    public var key: String = ""
    public var state: SessionState
}

/// The open terminal sessions, for the Terminal tile's count and the reconnect after the background.
@MainActor
@Observable
public final class SessionList {
    public static let shared = SessionList()
    public private(set) var sessions: [SessionInfo] = []

    public init() {}

    public var count: Int { sessions.count }

    @discardableResult
    public func open(title: String, host: String, key: String = "", id: UUID = UUID()) -> UUID {
        sessions.append(SessionInfo(id: id, title: title, host: host, key: key, state: .connecting))
        return id
    }

    public func setState(_ state: SessionState, for id: UUID) {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return }
        sessions[index].state = state
    }

    public func close(_ id: UUID) {
        sessions.removeAll { $0.id == id }
    }

    /// The app went to the background: iOS drops the connections, so none is shown as connected.
    public func markAllDisconnected() {
        for index in sessions.indices {
            if case .disconnected = sessions[index].state { continue }
            sessions[index].state = .disconnected(nil)
        }
    }

    /// Sessions open for one place, for the red count on its Terminal tile. The one on screen
    /// (`excluding`) isn't counted, so the tile doesn't show 1 while its terminal opens.
    public func count(forKey key: String, excluding shown: UUID? = nil) -> Int {
        sessions.filter { $0.key == key && $0.id != shown }.count
    }

    /// The sessions connected or connecting, noted when the app goes to the background.
    public func live() -> [UUID] {
        sessions.filter { if case .disconnected = $0.state { false } else { true } }.map(\.id)
    }

    /// Of the sessions that were live before the background, the ones that are down now and
    /// should connect again when the app comes back. Closed sessions are left out.
    public func toReconnect(_ live: [UUID]) -> [UUID] {
        sessions.filter { info in
            guard live.contains(info.id), case .disconnected = info.state else { return false }
            return true
        }.map(\.id)
    }

    /// The sessions open for one place, oldest first, for Close Sessions on its Terminal tile.
    public func ids(forKey key: String) -> [UUID] {
        sessions.filter { $0.key == key }.map(\.id)
    }
}
