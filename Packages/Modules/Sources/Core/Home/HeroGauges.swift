import Foundation

/// The gauges on Home's one-machine card, picked in its long-press menu: up to four of CPU, Memory, Temp, Load and each drive's use, in the order
/// they were picked. Saved on this device.
public struct HeroGauges: RawRepresentable, Hashable, Sendable {
    public static let limit = 4
    public static let defaults = ["cpu", "memory", "temp", "load"]

    public private(set) var keys: [String]

    public init() { keys = Self.defaults }

    public init?(rawValue: String) {
        guard let saved = try? JSONDecoder().decode([String].self, from: Data(rawValue.utf8)), !saved.isEmpty else { return nil }
        keys = Array(saved.prefix(Self.limit))
    }

    public var rawValue: String {
        guard let data = try? JSONEncoder().encode(keys) else { return "[]" }
        return String(decoding: data, as: UTF8.self)
    }

    /// The key for a drive's gauge, from its `DiskUsage.name`.
    public static func diskKey(_ name: String) -> String { "disk:\(name)" }

    public var canAdd: Bool { keys.count < Self.limit }

    /// Adds a gauge when there is room, or removes it unless it is the last one.
    public mutating func toggle(_ key: String) {
        if let index = keys.firstIndex(of: key) {
            if keys.count > 1 { keys.remove(at: index) }
        } else if canAdd {
            keys.append(key)
        }
    }

    /// Drops picked gauges this machine can't show (no temperature sensor, a drive that went
    /// away), so they don't hold a place. Keeps them all if none would be left.
    public mutating func keep(available: [String]) {
        let kept = shown(available: available)
        if !kept.isEmpty { keys = kept }
    }

    /// The picked gauges this machine can show, in order.
    public func shown(available: [String]) -> [String] {
        keys.filter(available.contains)
    }
}
