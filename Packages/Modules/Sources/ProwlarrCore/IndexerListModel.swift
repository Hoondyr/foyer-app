import Core
import Foundation
import LibraryManagerCore
import Observation

public enum IndexerSort: String, CaseIterable, Sendable {
    case name, priority, `protocol`

    public var title: String {
        switch self {
        case .name: "Name"
        case .priority: "Priority"
        case .protocol: "Protocol"
        }
    }
}

public enum IndexerFilter: String, CaseIterable, Sendable {
    case all, enabled, disabled, failing

    public var title: String {
        switch self {
        case .all: "All"
        case .enabled: "Enabled"
        case .disabled: "Disabled"
        case .failing: "Failing"
        }
    }
}

/// What Test All found, across every ticked server.
public struct TestAllOutcome: Equatable, Sendable {
    public struct Failure: Equatable, Sendable {
        public let server: ServerTag
        public let name: String
        public let message: String
    }

    public var passed = 0
    public var failed: [Failure] = []
    /// Names the server after each failed indexer when several servers were tested.
    public var severalServers = false
    /// Servers that couldn't run the test at all.
    public var serverFailures: [ServerFailure] = []

    public var isFailure: Bool { !failed.isEmpty || !serverFailures.isEmpty }

    /// "All 5 indexers passed." or "2 indexers failed: NZBgeek, 1337x", plus servers that didn't answer.
    public var message: String {
        var parts: [String] = []
        if failed.isEmpty {
            if passed == 0, serverFailures.isEmpty {
                parts.append("No enabled indexers to test.")
            } else if passed > 0 {
                parts.append(passed == 1 ? "The indexer passed." : "All \(passed) indexers passed.")
            }
        } else {
            let names = failed.map { severalServers ? "\($0.name) on \($0.server.name)" : $0.name }.joined(separator: ", ")
            parts.append(failed.count == 1 ? "1 indexer failed: \(names)" : "\(failed.count) indexers failed: \(names)")
        }
        for failure in serverFailures {
            parts.append("Failed on \(failure.server.name): \(failure.error.userMessage)")
        }
        return parts.joined(separator: " ")
    }
}

/// The indexers of every ticked Prowlarr server: load, sort, filter, switch on and off, delete, test.
@MainActor
@Observable
public final class IndexerListModel {
    public private(set) var state: Loadable<[Served<ProwlarrIndexer>]> = .idle
    public private(set) var failures: [ServerFailure] = []
    public var sort: IndexerSort = .name
    public var filter: IndexerFilter = .all

    @ObservationIgnored public let servers: [ServerClient<any ProwlarrServicing>]
    @ObservationIgnored private let now: @Sendable () -> Date

    public init(servers: [ServerClient<any ProwlarrServicing>], now: @escaping @Sendable () -> Date = { Date() }) {
        self.servers = servers
        self.now = now
    }

    public var summary: IndexerHealthSummary {
        IndexerHealthSummary.make(state.value ?? [], now: now())
    }

    public func state(of row: Served<ProwlarrIndexer>) -> IndexerState { IndexerState.of(row.item, now: now()) }

    /// The rows the filter keeps, in the chosen order; ties by name, then server name.
    public var visible: [Served<ProwlarrIndexer>] {
        let date = now()
        let kept = (state.value ?? []).filter { row in
            switch filter {
            case .all: true
            case .enabled: row.item.enable
            case .disabled: !row.item.enable
            case .failing: IndexerState.of(row.item, now: date).isFailing
            }
        }
        return kept.sorted { a, b in
            switch sort {
            case .name: break
            case .priority where a.item.priority != b.item.priority: return a.item.priority < b.item.priority
            case .protocol where a.item.protocol != b.item.protocol: return a.item.protocol.title < b.item.protocol.title
            default: break
            }
            let names = a.item.name.localizedStandardCompare(b.item.name)
            if names != .orderedSame { return names == .orderedAscending }
            return a.server.name.localizedStandardCompare(b.server.name) == .orderedAscending
        }
    }

    public func load() async {
        let previous = state.value
        state = .loading(previous: previous)
        do throws(APIError) {
            let result = try await MultiServerLoad.all(servers) { (client: any ProwlarrServicing) async throws(APIError) -> [ProwlarrIndexer] in
                try await client.indexersWithStatus()
            }
            if result.items.isEmpty, let first = result.failures.first, result.failures.count == servers.count {
                failures = []
                state = .failed(first.error, previous: previous)
                return
            }
            failures = result.failures
            state = .loaded(result.items)
        } catch {
            state = error == .cancelled || Task.isCancelled ? .restoring(previous) : .failed(error, previous: previous)
        }
    }

    /// Shows the change at once and puts it back if the server says no.
    public func setEnabled(_ id: ServedID, _ on: Bool) async throws(APIError) {
        guard let client = client(for: id.server), let old = row(id)?.item.enable else { throw .notFound }
        update(id) { $0.enable = on }
        do {
            try await client.setIndexerEnabled(id: id.item, on)
        } catch {
            update(id) { $0.enable = old }
            throw error
        }
    }

    public func delete(_ id: ServedID) async throws(APIError) {
        guard let client = client(for: id.server) else { throw .notFound }
        try await client.deleteIndexer(id: id.item)
        if let rows = state.value { state = .loaded(rows.filter { $0.id != id }) }
    }

    public func test(_ id: ServedID) async throws(APIError) {
        guard let client = client(for: id.server) else { throw .notFound }
        try await client.testIndexer(id: id.item)
    }

    /// Tests every indexer on every ticked server, then reloads so new failures show.
    public func testAll() async -> TestAllOutcome {
        let answers = await MultiServerLoad.perServer(servers) { (server: ServerClient<any ProwlarrServicing>) async throws(APIError) -> [IndexerTestResult] in
            try await server.client.testAllIndexers()
        }
        var outcome = TestAllOutcome()
        outcome.severalServers = servers.count > 1
        let rows = state.value ?? []
        for answer in answers {
            switch answer.result {
            case let .success(results):
                for result in results {
                    if result.isValid {
                        outcome.passed += 1
                    } else {
                        let name = rows.first { $0.server.id == answer.server.id && $0.item.id == result.id }?.item.name ?? "Indexer \(result.id)"
                        outcome.failed.append(.init(server: answer.server, name: name, message: result.failures.first ?? ""))
                    }
                }
            case let .failure(error):
                if error != .cancelled { outcome.serverFailures.append(ServerFailure(server: answer.server, error: error)) }
            }
        }
        return outcome
    }

    public func row(_ id: ServedID) -> Served<ProwlarrIndexer>? { state.value?.first { $0.id == id } }

    public func client(for server: UUID) -> (any ProwlarrServicing)? {
        servers.first { $0.tag.id == server }?.client
    }

    private func update(_ id: ServedID, _ change: (inout ProwlarrIndexer) -> Void) {
        guard var rows = state.value, let index = rows.firstIndex(where: { $0.id == id }) else { return }
        change(&rows[index].item)
        state = .loaded(rows)
    }
}
