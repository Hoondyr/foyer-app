/// Decides when a screen loads for a key (such as the chosen server). `.task(id:)` runs again
/// every time a tab comes back on screen; the gate skips the reload when the last load for this
/// key finished and nothing started since. It also drops a slow result for a key that's no
/// longer current, so a server you switched away from can't replace the one you're on.
public struct LoadGate<Key: Equatable> {
    private var loaded: Key?

    public init() {}

    /// Call when the task runs. True means load now.
    public mutating func start(_ key: Key) -> Bool {
        if loaded == key { return false }
        // Nothing counts as loaded until this load finishes, so an interrupted one is redone.
        loaded = nil
        return true
    }

    /// Call when a load for `key` succeeded. True means show it; false means it's stale.
    public mutating func finish(_ key: Key, current: Key) -> Bool {
        guard key == current else { return false }
        loaded = key
        return true
    }
}
