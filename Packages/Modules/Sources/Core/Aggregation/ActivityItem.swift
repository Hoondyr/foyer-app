import Foundation

public enum ActivityStatus: String, Sendable, CaseIterable {
    case downloading, queued, paused, importing, completed, warning, failed, unknown

    /// Display order: active and attention-needing items first.
    public var sortRank: Int {
        switch self {
        case .downloading: 0
        case .importing: 1
        case .warning: 2
        case .failed: 3
        case .paused: 4
        case .queued: 5
        case .completed: 6
        case .unknown: 7
        }
    }
}

/// One download in a queue, from any service.
public struct ActivityItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String?
    public let progress: Double
    public let status: ActivityStatus
    public let timeLeft: Duration?
    public let sizeBytes: Int64
    public let message: String?
    public let instanceID: UUID
    public let kindID: String
    /// The download client's id, used to find the files for a manual import.
    public let downloadID: String?
    /// The download finished but is waiting or blocked on import, so the user may need to step in.
    public let needsImportAction: Bool

    public init(
        id: String, title: String, subtitle: String?, progress: Double, status: ActivityStatus,
        timeLeft: Duration?, sizeBytes: Int64, message: String?, instanceID: UUID, kindID: String,
        downloadID: String? = nil, needsImportAction: Bool = false
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.progress = progress
        self.status = status
        self.timeLeft = timeLeft
        self.sizeBytes = sizeBytes
        self.message = message
        self.instanceID = instanceID
        self.kindID = kindID
        self.downloadID = downloadID
        self.needsImportAction = needsImportAction
    }
}

/// A service instance with a download queue.
public protocol ActivitySource: Sendable {
    var instance: ServiceInstance { get }
    func items() async throws(APIError) -> [ActivityItem]
    func remove(itemID: String, blocklist: Bool) async throws(APIError)
    /// Asks the server to check its download clients now, like the web UI's Queue refresh button,
    /// and waits briefly for that to finish. Quiet on failure: the queue load after it reports problems.
    func refreshFromDownloadClients() async
}

extension ActivitySource {
    public func refreshFromDownloadClients() async {}
}
