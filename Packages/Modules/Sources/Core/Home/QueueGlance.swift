import Foundation

/// What Home's Downloading card shows: the first few queue items, downloading ones first.
public struct QueueGlance: Equatable, Sendable {
    public let rows: [ActivityItem]
    public let total: Int
    public let downloading: Int

    public init(items: [ActivityItem], limit: Int = 3) {
        let ordered = items.enumerated()
            .sorted { a, b in
                let x = a.element.status == .downloading, y = b.element.status == .downloading
                return x != y ? x : a.offset < b.offset
            }
            .map(\.element)
        rows = Array(ordered.prefix(limit))
        total = items.count
        downloading = items.count(where: { $0.status == .downloading })
    }
}
