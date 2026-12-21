import Foundation
import Observation

/// Every server's history in one list, paged as the user scrolls.
@MainActor
@Observable
public final class HistoryFeed {
    public nonisolated static let pageSize = 50

    public var filter: HistoryFilter = .all
    public private(set) var items: [HistoryItem] = []
    public private(set) var failures: [SourceFailure] = []
    public private(set) var hasLoaded = false
    public private(set) var hasMore = false
    public private(set) var isLoadingMore = false
    /// Counts finished load-more calls, so a list can ask again when a page added no rows.
    public private(set) var pageLoads = 0

    @ObservationIgnored private let sources: [any HistorySource]
    @ObservationIgnored private var merge = HistoryMerge()
    /// Bumped by every reload, so a page from before it is dropped.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var isReloading = false
    /// The filter the rows on screen were loaded with.
    @ObservationIgnored private var loadedFilter: HistoryFilter?

    public init(sources: [any HistorySource]) {
        self.sources = sources
    }

    public func reload() async {
        generation += 1
        let current = generation
        isLoadingMore = false
        isReloading = true
        // Rows from another filter would be wrong, so drop them and show loading instead.
        if let loadedFilter, loadedFilter != filter {
            merge = HistoryMerge()
            items = []
            failures = []
            hasMore = false
            hasLoaded = false
        }
        let requested = filter
        let results = await fetch(sources.map { ($0, 1) })
        guard current == generation else { return }
        isReloading = false
        // Leaving the screen cancels the load; that isn't a server failure.
        guard !Task.isCancelled else { return }
        var fresh = HistoryMerge()
        var newFailures: [SourceFailure] = []
        apply(results, to: &fresh, failures: &newFailures)
        merge = fresh
        failures = newFailures
        publish()
        hasLoaded = true
        loadedFilter = requested
    }

    public func loadMore() async {
        guard !isLoadingMore, !isReloading, merge.hasMore else { return }
        let current = generation
        isLoadingMore = true
        let lanes = merge.lanesToLoad
        let requests = sources.compactMap { source in
            lanes.contains(source.instance.id) ? (source, merge.lanes[source.instance.id]?.nextPage ?? 1) : nil
        }
        let results = await fetch(requests)
        guard current == generation else { return }
        isLoadingMore = false
        pageLoads += 1
        guard !Task.isCancelled else { return }
        var newFailures = failures
        apply(results, to: &merge, failures: &newFailures)
        failures = newFailures
        publish()
    }

    /// Marks a grab as failed and reloads. Anything other than a grab is left alone.
    public func markFailed(_ item: HistoryItem) async throws(APIError) {
        guard item.event.canMarkFailed else { return }
        guard let source = sources.first(where: { $0.instance.id == item.instanceID }) else { throw .notFound }
        try await source.markFailed(item)
        await reload()
    }

    private func publish() {
        items = merge.visible
        hasMore = merge.hasMore
    }

    private func apply(_ results: [(any HistorySource, Result<HistoryPage, APIError>)], to merge: inout HistoryMerge, failures: inout [SourceFailure]) {
        for (source, result) in results {
            switch result {
            case let .success(page):
                merge.append(page, to: source.instance.id, pageSize: Self.pageSize)
            case .failure(.cancelled):
                // Cancelled, not failed: the lane stays as it was and is asked again next time.
                continue
            case let .failure(error):
                merge.stopPaging(source.instance.id)
                failures.removeAll { $0.instance.id == source.instance.id }
                failures.append(SourceFailure(instance: source.instance, error: error))
            }
        }
        failures.sort { $0.instance.name < $1.instance.name }
    }

    private struct Answer: Sendable {
        let position: Int
        let source: any HistorySource
        let result: Result<HistoryPage, APIError>
    }

    /// Each answer carries its own source, never matched back up by position: the optimised
    /// build paired answers with the wrong server that way (found in 12b).
    private func fetch(_ requests: [(any HistorySource, Int)]) async -> [(any HistorySource, Result<HistoryPage, APIError>)] {
        let filter = filter
        let size = Self.pageSize
        return await withTaskGroup(of: Answer.self) { group in
            for position in requests.indices {
                let (source, page) = requests[position]
                group.addTask { [source, page, position] in
                    let result: Result<HistoryPage, APIError>
                    do {
                        result = .success(try await source.history(page: page, pageSize: size, filter: filter))
                    } catch let error as APIError {
                        result = .failure(error)
                    } catch {
                        result = .failure(.cancelled)
                    }
                    return Answer(position: position, source: source, result: result)
                }
            }
            var answers: [Answer] = []
            for await answer in group { answers.append(answer) }
            answers.sort { $0.position < $1.position }
            return answers.map { ($0.source, $0.result) }
        }
    }
}
