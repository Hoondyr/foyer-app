import Foundation

/// One value of one line at one time, ready for Swift Charts.
public struct ChartPoint: Hashable, Sendable, Identifiable {
    public let date: Date
    public let series: String
    public let value: Double

    public init(date: Date, series: String, value: Double) {
        self.date = date
        self.series = series
        self.value = value
    }

    public var id: String { "\(series)|\(date.timeIntervalSince1970)" }
}

/// Turns stats records into chart lines. A record that doesn't report a value adds no point.
public enum ChartSeries {
    public static func cpu(_ records: [StatsRecord]) -> [ChartPoint] {
        points(records, "CPU") { $0.cpu }
    }

    /// Used memory as a percentage; from bytes when the agent sends them.
    public static func memoryPercent(_ records: [StatsRecord]) -> [ChartPoint] {
        points(records, "Memory") { memoryPercent($0) }
    }

    public static func diskPercent(_ records: [StatsRecord]) -> [ChartPoint] {
        points(records, "Disk") { $0.diskPercent }
    }

    /// Bytes per second, "Read" and "Write".
    public static func diskIO(_ records: [StatsRecord]) -> [ChartPoint] {
        points(records, "Read") { $0.diskIO.count == 2 ? $0.diskIO[0] : nil }
            + points(records, "Write") { $0.diskIO.count == 2 ? $0.diskIO[1] : nil }
    }

    /// Bytes per second, "Sent" and "Received".
    public static func network(_ records: [StatsRecord]) -> [ChartPoint] {
        points(records, "Sent") { sent($0) } + points(records, "Received") { received($0) }
    }

    /// One line per sensor, the `limit` hottest by their latest reading.
    public static func temperatures(_ records: [StatsRecord], limit: Int = 6) -> [ChartPoint] {
        var latest: [String: Double] = [:]
        for record in records {
            for (name, value) in record.stats.temperatures { latest[name] = value }
        }
        let hottest = latest.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(limit).map(\.key)
        return hottest.flatMap { name in points(records, name) { $0.temperatures[name] } }
    }

    /// Each GPU's use, named by the GPU.
    public static func gpu(_ records: [StatsRecord]) -> [ChartPoint] {
        let ids = Set(records.flatMap { $0.stats.gpus.keys }).sorted()
        return ids.flatMap { id in
            let name = records.lazy.compactMap { $0.stats.gpus[id]?.name }.last ?? "GPU \(id)"
            return points(records, name) { $0.gpus[id]?.usage }
        }
    }

    /// One line per core, "Core 0", "Core 1", ….
    public static func cores(_ records: [StatsRecord]) -> [ChartPoint] {
        let count = records.map(\.stats.cpuCores.count).max() ?? 0
        return (0..<count).flatMap { index in
            points(records, "Core \(index)") { $0.cpuCores.count > index ? $0.cpuCores[index] : nil }
        }
    }

    /// One interface's upload and download, bytes per second.
    public static func interface(_ records: [StatsRecord], name: String) -> [ChartPoint] {
        points(records, "Upload") { value($0.interfaces[name], 0) } + points(records, "Download") { value($0.interfaces[name], 1) }
    }

    /// One extra disk's read and write, bytes per second.
    public static func extraDisk(_ records: [StatsRecord], name: String) -> [ChartPoint] {
        points(records, "Read") { $0.extraDisks[name]?.readBytes } + points(records, "Write") { $0.extraDisks[name]?.writeBytes }
    }

    public static func sensor(_ records: [StatsRecord], name: String) -> [ChartPoint] {
        points(records, name) { $0.temperatures[name] }
    }

    // MARK: - Helpers

    static func memoryPercent(_ stats: SystemStats) -> Double? {
        if stats.memoryBytes.count >= 2, stats.memoryBytes[0] > 0 {
            return stats.memoryBytes[1] / stats.memoryBytes[0] * 100
        }
        return stats.memoryPercent
    }

    static func sent(_ stats: SystemStats) -> Double? {
        stats.bandwidth.count == 2 ? stats.bandwidth[0] : stats.networkSentMB.map { $0 * 1_048_576 }
    }

    static func received(_ stats: SystemStats) -> Double? {
        stats.bandwidth.count == 2 ? stats.bandwidth[1] : stats.networkReceivedMB.map { $0 * 1_048_576 }
    }

    private static func value(_ array: [Double]?, _ index: Int) -> Double? {
        guard let array, array.count > index else { return nil }
        return array[index]
    }

    private static func points(_ records: [StatsRecord], _ series: String, _ pick: (SystemStats) -> Double?) -> [ChartPoint] {
        records.compactMap { record in pick(record.stats).map { ChartPoint(date: record.created, series: series, value: $0) } }
    }
}
