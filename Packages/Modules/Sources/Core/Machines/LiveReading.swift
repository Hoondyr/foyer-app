import Foundation

/// Live CPU, RAM and temperature for a machine, read over SSH every few seconds.
public struct LiveReading: Hashable, Sendable {
    /// Percent busy, or nil until two samples are in.
    public var cpu: Double?
    /// Percent of memory in use.
    public var memory: Double?
    /// The hottest sensor, °C, or nil when the machine has none.
    public var temperature: Double?

    public init(cpu: Double? = nil, memory: Double? = nil, temperature: Double? = nil) {
        self.cpu = cpu
        self.memory = memory
        self.temperature = temperature
    }
}

extension MachineSummary {
    /// This card with live numbers laid over Beszel's: the reading for the card itself, else for
    /// an SSH host joined to it. A value the reading doesn't have keeps Beszel's.
    public func applyingLive(_ readings: [MachineID: LiveReading]) -> MachineSummary {
        let reading = readings[id] ?? joined.lazy.filter { $0.role == .ssh }.compactMap { readings[$0.id] }.first
        guard let reading else { return self }
        var copy = self
        copy.cpu = reading.cpu ?? cpu
        copy.memory = reading.memory ?? memory
        copy.temperature = reading.temperature ?? temperature
        return copy
    }
}
