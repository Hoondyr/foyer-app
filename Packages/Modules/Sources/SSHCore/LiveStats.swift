import Core
import Foundation

/// One read of a Linux host's load: CPU counters, memory and the hottest sensor.
public struct LiveSample: Hashable, Sendable {
    public let cpuTotal: UInt64
    public let cpuIdle: UInt64
    public let memory: Double?
    public let temperature: Double?
}

/// The command the live numbers run over SSH, and how its output becomes a `LiveReading`.
/// Plain files every Linux has; nothing to install on the server.
public enum LiveStats {
    public static let command = "head -n 1 /proc/stat; grep -E '^(MemTotal|MemAvailable):' /proc/meminfo; "
        + "cat /sys/class/thermal/thermal_zone*/temp 2>/dev/null; true"

    public static func parse(_ output: String) -> LiveSample? {
        var cpu: (total: UInt64, idle: UInt64)?
        var memTotal: Double?
        var memAvailable: Double?
        var hottest: Double?
        for raw in output.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let fields = line.split(whereSeparator: \.isWhitespace)
            if fields.first == "cpu" {
                let values = fields.dropFirst().compactMap { UInt64($0) }
                guard values.count >= 4 else { continue }
                // user nice system idle iowait irq softirq steal (guest time is already in user)
                let counted = values.prefix(8)
                let idle = values[3] + (values.count > 4 ? values[4] : 0)
                cpu = (counted.reduce(0, +), idle)
            } else if fields.first == "MemTotal:", fields.count >= 2 {
                memTotal = Double(fields[1])
            } else if fields.first == "MemAvailable:", fields.count >= 2 {
                memAvailable = Double(fields[1])
            } else if fields.count == 1, let milli = Double(fields[0]) {
                let celsius = milli / 1000
                if (1...150).contains(celsius) { hottest = max(hottest ?? celsius, celsius) }
            }
        }
        guard let cpu else { return nil }
        var memory: Double?
        if let memTotal, let memAvailable, memTotal > 0 { memory = 100 * (1 - memAvailable / memTotal) }
        return LiveSample(cpuTotal: cpu.total, cpuIdle: cpu.idle, memory: memory, temperature: hottest)
    }

    /// CPU needs two samples: the share of time not idle between them.
    public static func reading(previous: LiveSample?, current: LiveSample) -> LiveReading {
        var cpu: Double?
        if let previous, current.cpuTotal > previous.cpuTotal, current.cpuIdle >= previous.cpuIdle {
            let total = Double(current.cpuTotal - previous.cpuTotal)
            let idle = Double(current.cpuIdle - previous.cpuIdle)
            cpu = min(100, max(0, 100 * (1 - idle / total)))
        }
        return LiveReading(cpu: cpu, memory: current.memory, temperature: current.temperature)
    }
}
