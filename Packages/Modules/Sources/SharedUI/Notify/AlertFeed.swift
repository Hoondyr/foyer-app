import Core
import Foundation

/// Something to notify about, checked every 60 seconds while Foyer is open and at each
/// background refresh.
public struct AlertFeed: Sendable {
    public let kind: AlertKind
    /// Where the watcher remembers what this feed saw: the kind's id, then the server, so one
    /// server failing to load never makes another's items look new.
    public let key: String
    /// The items there now, or nil when the check failed (nothing is learned or notified).
    public let check: @Sendable () async -> [AlertItem]?
    /// The check already returns only what changed (a machine going down), so it is notified
    /// as is instead of being compared with the last check.
    public let isDirect: Bool

    public init(kind: AlertKind, serverID: UUID, part: String? = nil, isDirect: Bool = false,
                check: @escaping @Sendable () async -> [AlertItem]?) {
        self.init(kind: kind, key: [kind.id, part, serverID.uuidString.lowercased()].compactMap { $0 }.joined(separator: "."),
                  isDirect: isDirect, check: check)
    }

    /// `key` must start with the kind's id, so turning the kind on again forgets it.
    public init(kind: AlertKind, key: String, isDirect: Bool = false, check: @escaping @Sendable () async -> [AlertItem]?) {
        self.kind = kind
        self.key = key
        self.isDirect = isDirect
        self.check = check
    }
}
