import Core
import Foundation
import LibraryManagerCore

/// Whether an indexer is in use, switched off, or skipped by Prowlarr after failures.
public enum IndexerState: Hashable, Sendable {
    case working
    case disabled
    /// Prowlarr skips it until `until`; `since` is when it first failed.
    case failing(until: Date?, since: Date?)

    /// Off wins; then a back-off still running; anything else works.
    public static func of(_ indexer: ProwlarrIndexer, now: Date) -> IndexerState {
        guard indexer.enable else { return .disabled }
        if let till = indexer.status?.disabledTill, till > now {
            return .failing(until: till, since: indexer.status?.initialFailure ?? indexer.status?.mostRecentFailure)
        }
        return .working
    }

    public var isFailing: Bool {
        if case .failing = self { return true }
        return false
    }

    /// "Disabled", "Disabled until 21:40" or "Failing since 20:12"; nil while it works.
    public func line(now: Date, calendar: Calendar = .current) -> String? {
        switch self {
        case .working: return nil
        case .disabled: return "Disabled"
        case let .failing(until, since):
            if let until { return "Disabled until \(Self.time(until, now: now, calendar: calendar))" }
            if let since { return "Failing since \(Self.time(since, now: now, calendar: calendar))" }
            return "Failing"
        }
    }

    /// The time alone for today, else the day and time.
    static func time(_ date: Date, now: Date, calendar: Calendar) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        if !calendar.isDate(date, inSameDayAs: now) {
            style = Date.FormatStyle(date: .abbreviated, time: .shortened)
            style.calendar = calendar
            style.timeZone = calendar.timeZone
        }
        return date.formatted(style)
    }
}

/// Home's glance: how many enabled indexers work, and which fail.
public struct IndexerHealthSummary: Equatable, Sendable {
    public let working: Int
    public let enabled: Int
    /// Failing indexers by server name, then indexer name.
    public let failing: [Served<ProwlarrIndexer>]

    public static let empty = IndexerHealthSummary(working: 0, enabled: 0, failing: [])

    public init(working: Int, enabled: Int, failing: [Served<ProwlarrIndexer>]) {
        self.working = working
        self.enabled = enabled
        self.failing = failing
    }

    public static func make(_ indexers: [Served<ProwlarrIndexer>], now: Date) -> IndexerHealthSummary {
        let enabled = indexers.filter(\.item.enable)
        let failing = enabled.filter { IndexerState.of($0.item, now: now).isFailing }.sorted {
            if $0.server.name != $1.server.name { return $0.server.name.localizedStandardCompare($1.server.name) == .orderedAscending }
            return $0.item.name.localizedStandardCompare($1.item.name) == .orderedAscending
        }
        return IndexerHealthSummary(working: enabled.count - failing.count, enabled: enabled.count, failing: failing)
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.working == rhs.working && lhs.enabled == rhs.enabled && lhs.failing.map(\.id) == rhs.failing.map(\.id)
    }
}

extension ProwlarrIndexer {
    /// The indexers with their failure records joined in.
    public static func joined(_ indexers: [ProwlarrIndexer], _ statuses: [IndexerStatus]) -> [ProwlarrIndexer] {
        let byIndexer = Dictionary(statuses.map { ($0.indexerId, $0) }, uniquingKeysWith: { first, _ in first })
        return indexers.map { indexer in
            var joined = indexer
            joined.status = byIndexer[indexer.id]
            return joined
        }
    }
}

extension ProwlarrServicing {
    /// Indexers and their failure records, asked for together.
    public func indexersWithStatus() async throws(APIError) -> [ProwlarrIndexer] {
        async let list = indexers()
        async let statuses = indexerStatuses()
        let found: [ProwlarrIndexer]
        do {
            found = try await list
        } catch {
            throw (error as? APIError) ?? .cancelled
        }
        // Without statuses the list is still right about what's switched on.
        let records = (try? await statuses) ?? []
        return ProwlarrIndexer.joined(found, records)
    }
}
