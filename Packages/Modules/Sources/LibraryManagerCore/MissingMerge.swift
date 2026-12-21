import Core
import Foundation

/// Wanted → Missing from several servers as one list, in the service's own order. Each server
/// pages on its own; a row shows only once no server that still has pages could send a row
/// that belongs above it, so a new page never pushes rows in above what's on screen.
public struct MissingMerge<Item: Identifiable & Sendable> where Item.ID == Int {
    private struct Lane {
        let server: ServerTag
        var rows: [Item] = []
        var total = 0
        var loadedPage = 0
        var stopped = false
        /// Rows dropped since the last page; each moves later server records up one place.
        var removedSincePage = 0
        var pageSize = 50
        /// The last record of the last page: where this server's next page starts. Unlike the
        /// last row on screen, it doesn't move when rows are unmonitored.
        var boundary: Item?

        var isFinished: Bool { stopped || rows.count >= total }
    }

    private let order: @Sendable (Item, Item) -> Bool
    private var lanes: [Lane] = []

    public init(order: @escaping @Sendable (Item, Item) -> Bool) {
        self.order = order
    }

    /// Adds one server's page. Rows that server already sent (a shifted page) are dropped.
    public mutating func append(_ page: PagedRecords<Item>, from server: ServerTag, pageSize: Int) {
        let index = laneIndex(server)
        let known = Set(lanes[index].rows.map(\.id))
        lanes[index].rows += page.records.filter { !known.contains($0.id) }
        lanes[index].total = page.totalRecords
        lanes[index].loadedPage = page.page
        lanes[index].pageSize = max(1, pageSize)
        lanes[index].removedSincePage = 0
        if let last = page.records.last { lanes[index].boundary = last }
        if page.records.isEmpty { lanes[index].stopped = true }
    }

    /// The server sent an empty page or failed: show what it has and stop waiting on it.
    public mutating func stopPaging(_ server: UUID) {
        guard let index = lanes.firstIndex(where: { $0.server.id == server }) else { return }
        lanes[index].stopped = true
    }

    /// Drops a row after it was unmonitored on its server.
    public mutating func remove(_ id: ServedID) {
        guard let index = lanes.firstIndex(where: { $0.server.id == id.server }),
              let row = lanes[index].rows.firstIndex(where: { $0.id == id.item }) else { return }
        lanes[index].rows.remove(at: row)
        lanes[index].total = max(0, lanes[index].total - 1)
        lanes[index].removedSincePage += 1
    }

    /// The page to ask this server for next, a page back after rows were removed so records
    /// that moved up aren't skipped.
    public func nextPage(_ server: UUID) -> Int {
        guard let lane = lanes.first(where: { $0.server.id == server }) else { return 1 }
        let stepBack = (lane.removedSincePage + lane.pageSize - 1) / lane.pageSize
        return max(1, lane.loadedPage + 1 - stepBack)
    }

    /// One complete order: the service's order, then server name, then server id, so ties
    /// across servers always fall the same way.
    private func before(_ lhs: Item, _ left: ServerTag, _ rhs: Item, _ right: ServerTag) -> Bool {
        if order(lhs, rhs) { return true }
        if order(rhs, lhs) { return false }
        switch left.name.localizedStandardCompare(right.name) {
        case .orderedAscending: return true
        case .orderedDescending: return false
        case .orderedSame: return left.id.uuidString < right.id.uuidString
        }
    }

    /// The earliest boundary among servers that still have pages; rows after it wait.
    private var cutoff: (item: Item, server: ServerTag)? {
        var best: (item: Item, server: ServerTag)?
        for lane in lanes where !lane.isFinished {
            guard let boundary = lane.boundary else { continue }
            if let current = best, !before(boundary, lane.server, current.item, current.server) { continue }
            best = (boundary, lane.server)
        }
        return best
    }

    /// Every server's rows merged in order (each server's own order kept), up to the cutoff.
    public var visible: [Served<Item>] {
        let cut = cutoff
        var heads = Array(repeating: 0, count: lanes.count)
        var merged: [Served<Item>] = []
        while true {
            var best: Int?
            for (index, lane) in lanes.enumerated() where heads[index] < lane.rows.count {
                guard let current = best else { best = index; continue }
                if before(lane.rows[heads[index]], lane.server, lanes[current].rows[heads[current]], lanes[current].server) {
                    best = index
                }
            }
            guard let index = best else { break }
            let row = lanes[index].rows[heads[index]]
            if let cut, before(cut.item, cut.server, row, lanes[index].server) { break }
            merged.append(Served(server: lanes[index].server, item: row))
            heads[index] += 1
        }
        return merged
    }

    public var hasMore: Bool { lanes.contains { !$0.isFinished } }

    /// The server whose next page could show more rows: the one holding the cutoff.
    public var lanesToLoad: [UUID] {
        if let cut = cutoff { return [cut.server.id] }
        return lanes.filter { !$0.isFinished }.map(\.server.id)
    }

    public var totalRecords: Int { lanes.reduce(0) { $0 + $1.total } }

    private mutating func laneIndex(_ server: ServerTag) -> Int {
        if let index = lanes.firstIndex(where: { $0.server.id == server.id }) { return index }
        lanes.append(Lane(server: server))
        return lanes.count - 1
    }
}
