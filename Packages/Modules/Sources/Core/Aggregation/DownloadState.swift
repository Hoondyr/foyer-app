import Foundation

/// Where one item (an episode, a movie, an album) stands in a server's download queue,
/// as its detail screen shows it.
public struct DownloadState: Hashable, Sendable {
    public let status: ActivityStatus
    /// Fraction downloaded, 0...1.
    public let progress: Double
    public let timeLeft: Duration?
    public let sizeBytes: Int64

    public init(status: ActivityStatus, progress: Double, timeLeft: Duration?, sizeBytes: Int64) {
        self.status = status
        self.progress = progress
        self.timeLeft = timeLeft
        self.sizeBytes = sizeBytes
    }

    /// When several downloads point at one item, the one Activity would list first wins.
    public static func preferred(_ current: DownloadState?, _ candidate: DownloadState) -> DownloadState {
        guard let current else { return candidate }
        return candidate.status.sortRank < current.status.sortRank ? candidate : current
    }

    /// Folds queue entries into one state per item id. Entries without an id are skipped.
    public static func byID<Record>(_ records: [Record], id: (Record) -> Int?, state: (Record) -> DownloadState) -> [Int: DownloadState] {
        var result: [Int: DownloadState] = [:]
        for record in records {
            guard let key = id(record) else { continue }
            result[key] = preferred(result[key], state(record))
        }
        return result
    }
}
