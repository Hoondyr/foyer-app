import Foundation

/// Merges several servers' paged histories into one newest-first list.
///
/// Each server pages on its own. Items are only shown down to the newest "oldest loaded"
/// date among servers that still have pages, so loading a later page never inserts an item
/// above what is already shown.
public struct HistoryMerge: Sendable {
    public struct Lane: Sendable {
        public var items: [HistoryItem] = []
        public var nextPage = 1
        public var hasMore = true
    }

    public var lanes: [UUID: Lane] = [:]

    public init() {}

    public mutating func append(_ page: HistoryPage, to instanceID: UUID, pageSize: Int) {
        var lane = lanes[instanceID] ?? Lane()
        // Servers page by offset, so a new event shifts records onto the next page.
        let known = Set(lane.items.map(\.id))
        lane.items += page.items.filter { !known.contains($0.id) }
        let loaded = lane.nextPage
        lane.nextPage += 1
        lane.hasMore = !page.items.isEmpty && loaded * pageSize < page.totalRecords
        lanes[instanceID] = lane
    }

    public mutating func stopPaging(_ instanceID: UUID) {
        var lane = lanes[instanceID] ?? Lane()
        lane.hasMore = false
        lanes[instanceID] = lane
    }

    private func oldest(_ lane: Lane) -> Date? { lane.items.map(\.date).min() }

    /// Items older than this aren't shown yet; nil when every lane is complete.
    public var cutoff: Date? {
        lanes.values.filter(\.hasMore).compactMap(oldest).max()
    }

    public var visible: [HistoryItem] {
        let all = lanes.values.flatMap(\.items)
        let shown = cutoff.map { cutoff in all.filter { $0.date >= cutoff } } ?? all
        return shown.sorted { $0.date != $1.date ? $0.date > $1.date : $0.id < $1.id }
    }

    public var hasMore: Bool { lanes.values.contains(where: \.hasMore) }

    /// The lanes holding the cutoff back: the next page should come from these.
    public var lanesToLoad: [UUID] {
        guard let cutoff else { return [] }
        return lanes.filter { $0.value.hasMore && oldest($0.value) == cutoff }.map(\.key).sorted { $0.uuidString < $1.uuidString }
    }
}
