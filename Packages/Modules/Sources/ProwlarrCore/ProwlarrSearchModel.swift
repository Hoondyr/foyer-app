import Core
import Foundation
import LibraryManagerCore
import Observation

/// The Newznab top-level categories the search can be narrowed to.
public enum SearchCategory: Int, CaseIterable, Sendable {
    case movies = 2000, tv = 5000, audio = 3000, books = 7000, console = 1000, pc = 4000, xxx = 6000, other = 8000

    public var title: String {
        switch self {
        case .movies: "Movies"
        case .tv: "TV"
        case .audio: "Audio"
        case .books: "Books"
        case .console: "Console"
        case .pc: "PC"
        case .xxx: "XXX"
        case .other: "Other"
        }
    }
}

public enum ProwlarrReleaseSort: String, CaseIterable, Sendable {
    case seeders, size, age, grabs, title

    public var title: String {
        switch self {
        case .seeders: "Seeders"
        case .size: "Size"
        case .age: "Age"
        case .grabs: "Grabs"
        case .title: "Title"
        }
    }
}

/// A search result with the server it came from.
public struct ServedRelease: Identifiable, Sendable {
    public let server: ServerTag
    public let release: ProwlarrRelease
    public var id: String { "\(server.id.uuidString)|\(release.id)" }

    public init(server: ServerTag, release: ProwlarrRelease) {
        self.server = server
        self.release = release
    }
}

/// Searches every indexer of the ticked servers at once and grabs a result.
@MainActor
@Observable
public final class ProwlarrSearchModel {
    public var query = ""
    public var categories: Set<SearchCategory> = []
    /// Indexers picked per server; none picked means all of that server's enabled indexers.
    public var indexerIDs: [UUID: Set<Int>] = [:]
    public var sort: ProwlarrReleaseSort = .seeders
    /// `.idle` until the first search.
    public private(set) var state: Loadable<[ServedRelease]> = .idle
    public private(set) var failures: [ServerFailure] = []

    @ObservationIgnored public let servers: [ServerClient<any ProwlarrServicing>]
    @ObservationIgnored private var generation = 0

    public init(servers: [ServerClient<any ProwlarrServicing>]) {
        self.servers = servers
    }

    /// The results in the chosen order; ties by title, then server name.
    public var results: [ServedRelease] {
        (state.value ?? []).sorted { a, b in
            let x = a.release, y = b.release
            switch sort {
            case .seeders where (x.seeders ?? -1) != (y.seeders ?? -1): return (x.seeders ?? -1) > (y.seeders ?? -1)
            case .size where x.size != y.size: return x.size > y.size
            case .grabs where (x.grabs ?? -1) != (y.grabs ?? -1): return (x.grabs ?? -1) > (y.grabs ?? -1)
            case .age where x.publishDate != y.publishDate: return (x.publishDate ?? .distantPast) > (y.publishDate ?? .distantPast)
            default: break
            }
            let titles = x.title.localizedStandardCompare(y.title)
            if titles != .orderedSame { return titles == .orderedAscending }
            return a.server.name.localizedStandardCompare(b.server.name) == .orderedAscending
        }
    }

    public var hasSearched: Bool {
        if case .idle = state { return false }
        return true
    }

    /// Runs the search on every ticked server. A newer search replaces an older one still running.
    public func search() async {
        let terms = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !terms.isEmpty else { return }
        generation += 1
        let current = generation
        let previous = state.value
        state = .loading(previous: previous)
        let categoryIDs = categories.map(\.rawValue).sorted()
        let picks = indexerIDs
        let answers = await MultiServerLoad.perServer(servers) { (server: ServerClient<any ProwlarrServicing>) async throws(APIError) -> [ProwlarrRelease] in
            try await server.client.search(query: terms, categories: categoryIDs, indexerIDs: (picks[server.tag.id] ?? []).sorted())
        }
        guard current == generation else { return }
        var items: [ServedRelease] = []
        var failed: [ServerFailure] = []
        var cancelled = Task.isCancelled
        for answer in answers {
            switch answer.result {
            case let .success(list): items += list.map { ServedRelease(server: answer.server, release: $0) }
            case let .failure(error):
                if error == .cancelled { cancelled = true } else { failed.append(ServerFailure(server: answer.server, error: error)) }
            }
        }
        if cancelled {
            state = .restoring(previous)
            return
        }
        if items.isEmpty, let first = failed.first, failed.count == servers.count {
            failures = []
            state = .failed(first.error, previous: previous)
            return
        }
        failures = failed
        state = .loaded(items)
    }

    public func grab(_ row: ServedRelease) async throws(APIError) {
        guard let client = servers.first(where: { $0.tag.id == row.server.id })?.client else { return }
        try await client.grab(row.release)
    }
}
