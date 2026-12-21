import Foundation

/// A tracked thing whose state changed between two checks (a machine going down).
public struct StateChange: Hashable, Sendable {
    public let id: String
    public let old: String
    public let new: String

    public init(id: String, old: String, new: String) {
        self.id = id
        self.old = old
        self.new = new
    }
}

/// What each feed saw at its last check, in UserDefaults, shared by the foreground loop and
/// background refresh so the same thing is never notified twice. A feed's key is its kind's id
/// plus its server (`downloadImported.<server id>`), so one server failing to load never makes
/// another server's items look new.
public final class SeenStore: @unchecked Sendable {
    private let defaults: UserDefaults
    private let lock = NSLock()

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private func idsKey(_ key: String) -> String { "alerts.seen.\(key)" }
    private func statesKey(_ key: String) -> String { "alerts.states.\(key)" }

    /// The items not there at the last check. The first check only learns and returns nothing.
    /// Only what is there now is remembered, so something that goes away and comes back
    /// (a health warning) notifies again.
    public func diff(key: String, current: [AlertItem]) -> [AlertItem] {
        lock.withLock {
            let stored = defaults.stringArray(forKey: idsKey(key))
            var ids: [String] = []
            var fresh: [AlertItem] = []
            var unique = Set<String>()
            for item in current where unique.insert(item.id).inserted {
                ids.append(item.id)
                if let stored, !stored.contains(item.id) { fresh.append(item) }
            }
            defaults.set(ids, forKey: idsKey(key))
            return fresh
        }
    }

    /// The tracked ids whose state differs from the last check. New ids and the first check
    /// only learn.
    public func changes(key: String, states: [String: String]) -> [StateChange] {
        lock.withLock {
            let stored = defaults.dictionary(forKey: statesKey(key)) as? [String: String]
            defaults.set(states, forKey: statesKey(key))
            guard let stored else { return [] }
            return states.keys.sorted().compactMap { id in
                guard let old = stored[id], let new = states[id], old != new else { return nil }
                return StateChange(id: id, old: old, new: new)
            }
        }
    }

    /// Forgets every feed whose key starts with `prefix` (a kind's id), so its next check learns.
    public func forget(prefix: String) {
        lock.withLock {
            for key in defaults.dictionaryRepresentation().keys
            where key.hasPrefix(idsKey(prefix)) || key.hasPrefix(statesKey(prefix)) {
                defaults.removeObject(forKey: key)
            }
        }
    }
}
