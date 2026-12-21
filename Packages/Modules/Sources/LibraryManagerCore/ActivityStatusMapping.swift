import Core
import Foundation

/// Maps a queue record's `status` and `trackedDownloadState` to one display status.
/// Problems win over progress: failed, then warning, then importing, then the plain status.
public func activityStatus(status: String?, trackedDownloadState: String?) -> ActivityStatus {
    let status = status?.lowercased() ?? ""
    let tracked = trackedDownloadState?.lowercased() ?? ""

    if status == "failed" || tracked == "failed" || tracked == "failedpending" { return .failed }
    if status == "warning" { return .warning }
    if tracked == "importpending" || tracked == "importing" { return .importing }
    if tracked == "imported" { return .completed }

    switch status {
    case "downloading": return .downloading
    case "queued", "delay": return .queued
    case "paused": return .paused
    case "completed": return .completed
    default: return .unknown
    }
}

/// True when a finished download is waiting or blocked on import, or the server flags a warning.
public func needsImportAction(status: String?, trackedDownloadState: String?) -> Bool {
    let tracked = trackedDownloadState?.lowercased() ?? ""
    return status?.lowercased() == "warning" || ["importpending", "importblocked", "failedpending"].contains(tracked)
}

/// The best human-readable problem for a queue record, if any.
public func queueMessage(errorMessage: String?, statusMessages: [QueueStatusMessage]) -> String? {
    if let errorMessage, !errorMessage.isEmpty { return errorMessage }
    return statusMessages.lazy.flatMap(\.messages).first
}

/// Formats "S01E05" (and " · Title" when there is one).
public func episodeLabel(season: Int, episode: Int, title: String?) -> String {
    let code = "S" + String(format: "%02d", season) + "E" + String(format: "%02d", episode)
    guard let title, !title.isEmpty else { return code }
    return "\(code) · \(title)"
}

/// One queue record as a detail screen's download state.
public func downloadState(status: String?, trackedDownloadState: String?, size: Double, sizeleft: Double, timeleft: String?) -> DownloadState {
    DownloadState(
        status: activityStatus(status: status, trackedDownloadState: trackedDownloadState),
        progress: downloadProgress(size: size, sizeLeft: sizeleft),
        timeLeft: TimeLeftParser.parse(timeleft),
        sizeBytes: Int64(size)
    )
}
