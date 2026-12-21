import Foundation

/// Reads Docker's log replies.
public enum DockerLogs {
    /// Lines from a log reply. A container without a TTY sends frames (one byte for the stream,
    /// three zero bytes, a four-byte big-endian length, then the text); one with a TTY sends
    /// plain text. Bytes that aren't UTF-8 are replaced, never dropped with the rest.
    public static func lines(from data: Data) -> [LogLine] {
        let bytes = [UInt8](data)
        guard isFramed(bytes) else { return split(bytes[...], stream: .stdout) }
        var lines: [LogLine] = []
        var stdout: [UInt8] = [], stderr: [UInt8] = []
        var index = 0
        while index + 8 <= bytes.count {
            let stream = bytes[index]
            let length = bytes[(index + 4)..<(index + 8)].reduce(0) { $0 << 8 | Int($1) }
            let start = index + 8
            let end = min(start + length, bytes.count)
            if stream == 2 { stderr += bytes[start..<end] } else { stdout += bytes[start..<end] }
            index = start + length
            // A frame can end mid-line; lines are cut where newlines fall, per stream.
            lines += takeLines(&stdout, stream: .stdout) + takeLines(&stderr, stream: .stderr)
        }
        if !stdout.isEmpty { lines += split(stdout[...], stream: .stdout) }
        if !stderr.isEmpty { lines += split(stderr[...], stream: .stderr) }
        return lines
    }

    /// Docker's "2026-12-13T10:00:05.123456789Z" as "1797156005.123456789" for `since`.
    public static func unixTime(_ timestamp: String) -> String? {
        guard let instant = instant(timestamp) else { return nil }
        return "\(instant.seconds).\(String(format: "%09d", instant.nanoseconds))"
    }

    /// Seconds and nanoseconds since 1970, for ordering lines exactly.
    public static func instant(_ timestamp: String) -> (seconds: Int, nanoseconds: Int)? {
        var nanos = 0
        var whole = timestamp
        if let dot = timestamp.firstIndex(of: ".") {
            let rest = timestamp[timestamp.index(after: dot)...]
            let zone = rest.firstIndex { !$0.isNumber } ?? rest.endIndex
            let digits = String(rest[..<zone].prefix(9))
            nanos = Int(digits.padding(toLength: 9, withPad: "0", startingAt: 0)) ?? 0
            whole = String(timestamp[..<dot]) + String(rest[zone...])
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        guard let date = formatter.date(from: whole) else { return nil }
        return (Int(date.timeIntervalSince1970.rounded(.down)), nanos)
    }

    static func isFramed(_ bytes: [UInt8]) -> Bool {
        bytes.count >= 8 && bytes[0] <= 2 && bytes[1] == 0 && bytes[2] == 0 && bytes[3] == 0
    }

    private static func takeLines(_ buffer: inout [UInt8], stream: LogLine.Stream) -> [LogLine] {
        guard let last = buffer.lastIndex(of: 0x0A) else { return [] }
        let complete = buffer[...last]
        buffer.removeSubrange(...last)
        return split(complete, stream: stream)
    }

    private static func split(_ bytes: ArraySlice<UInt8>, stream: LogLine.Stream) -> [LogLine] {
        var pieces = bytes.split(separator: 0x0A, omittingEmptySubsequences: false)
        // The empty piece after a final newline isn't a line.
        if pieces.last?.isEmpty == true { pieces.removeLast() }
        return pieces.map { raw in
            var text = String(decoding: raw, as: UTF8.self)
            if text.hasSuffix("\r") { text.removeLast() }
            return line(text, stream: stream)
        }
    }

    /// Splits "2026-12-13T10:00:05.123456789Z text" into its time and text.
    static func line(_ text: String, stream: LogLine.Stream) -> LogLine {
        if let space = text.firstIndex(of: " "), instant(String(text[..<space])) != nil {
            return LogLine(time: String(text[..<space]), text: String(text[text.index(after: space)...]), stream: stream)
        }
        return LogLine(time: nil, text: text, stream: stream)
    }
}

/// One reading from `containers/{id}/stats?stream=false`.
public struct StatsSample: Hashable, Sendable {
    /// Docker's formula: CPU time used ÷ system time passed × online CPUs × 100.
    public var cpuPercent: Double?
    /// Without the page cache (`inactive_file` on cgroup v2, `cache` on v1), as `docker stats` shows.
    public var memoryUsed: Double?
    public var memoryLimit: Double?
    /// Totals since the container started, every interface together.
    public var networkReceived: Double
    public var networkSent: Double
    public var read: Date?

    public init(cpuPercent: Double? = nil, memoryUsed: Double? = nil, memoryLimit: Double? = nil, networkReceived: Double = 0, networkSent: Double = 0, read: Date? = nil) {
        self.cpuPercent = cpuPercent
        self.memoryUsed = memoryUsed
        self.memoryLimit = memoryLimit
        self.networkReceived = networkReceived
        self.networkSent = networkSent
        self.read = read
    }

    static func decode(_ data: Data) throws -> StatsSample {
        struct Raw: Decodable {
            struct CPU: Decodable {
                struct Usage: Decodable { let total_usage: Double? }
                let cpu_usage: Usage?
                let system_cpu_usage: Double?
                let online_cpus: Double?
            }
            struct Memory: Decodable {
                let usage: Double?
                let limit: Double?
                let stats: [String: Double]?
            }
            struct Network: Decodable {
                let rx_bytes: Double?
                let tx_bytes: Double?
            }
            let read: String?
            let cpu_stats: CPU?
            let precpu_stats: CPU?
            let memory_stats: Memory?
            let networks: [String: Network]?
        }
        let raw = try JSONDecoder().decode(Raw.self, from: data)
        var sample = StatsSample()
        if let now = raw.cpu_stats, let before = raw.precpu_stats,
           let used = now.cpu_usage?.total_usage, let usedBefore = before.cpu_usage?.total_usage,
           let system = now.system_cpu_usage, let systemBefore = before.system_cpu_usage, system > systemBefore {
            let cpus = now.online_cpus ?? 1
            sample.cpuPercent = max(0, used - usedBefore) / (system - systemBefore) * cpus * 100
        }
        if let memory = raw.memory_stats, let usage = memory.usage {
            let cache = memory.stats?["inactive_file"] ?? memory.stats?["cache"] ?? 0
            sample.memoryUsed = max(0, usage - cache)
            sample.memoryLimit = memory.limit
        }
        for network in (raw.networks ?? [:]).values {
            sample.networkReceived += network.rx_bytes ?? 0
            sample.networkSent += network.tx_bytes ?? 0
        }
        sample.read = raw.read.flatMap(DockerDate.parse)
        return sample
    }

    /// Bytes per second received and sent between two readings; zero when time didn't move.
    public static func rates(from earlier: StatsSample, to later: StatsSample) -> (received: Double, sent: Double) {
        guard let start = earlier.read, let end = later.read else { return (0, 0) }
        let seconds = end.timeIntervalSince(start)
        guard seconds > 0 else { return (0, 0) }
        return (max(0, later.networkReceived - earlier.networkReceived) / seconds, max(0, later.networkSent - earlier.networkSent) / seconds)
    }
}
