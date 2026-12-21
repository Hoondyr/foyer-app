import Core
import Foundation
import Observation

/// One Bazarr wanted list (Missing Subtitles), loaded in pages as the end scrolls into view.
/// Pages from before a reload are ignored.
@MainActor
@Observable
public final class WantedList<Item: Identifiable & Sendable> {
    public typealias Loader = @Sendable (_ start: Int, _ length: Int) async throws(APIError) -> BazarrPage<Item>

    public private(set) var state: Loadable<[Item]> = .idle
    public private(set) var total = 0
    public private(set) var isLoadingMore = false
    public var loadMoreError: APIError?

    @ObservationIgnored private let pageSize: Int
    @ObservationIgnored private let loader: Loader

    public init(pageSize: Int = 50, load: @escaping Loader) {
        self.pageSize = pageSize
        loader = load
    }

    @ObservationIgnored private var generation = 0

    public var hasMore: Bool {
        guard let rows = state.value else { return false }
        return rows.count < total
    }

    public func reload() async {
        generation += 1
        let current = generation
        isLoadingMore = false
        let previous = state.value
        state = .loading(previous: previous)
        do throws(APIError) {
            let page = try await loader(0, pageSize)
            guard current == generation else { return }
            total = page.total
            state = .loaded(page.items)
            loadMoreError = nil
        } catch {
            guard current == generation else { return }
            state = error == .cancelled ? .restoring(previous) : .failed(error, previous: previous)
        }
    }

    public func loadMore() async {
        guard !isLoadingMore, hasMore, let rows = state.value else { return }
        let current = generation
        isLoadingMore = true
        loadMoreError = nil
        do throws(APIError) {
            let page = try await loader(rows.count, pageSize)
            guard current == generation else { return }
            isLoadingMore = false
            total = page.total
            // A row removed elsewhere shifts the server's pages: skip rows already shown.
            let shown = Set(rows.map(\.id))
            state = .loaded(rows + page.items.filter { !shown.contains($0.id) })
        } catch {
            guard current == generation else { return }
            isLoadingMore = false
            if error != .cancelled { loadMoreError = error }
        }
    }

    /// Drops a row after it was fixed, so the list doesn't need a reload.
    public func remove(_ id: Item.ID) {
        guard let rows = state.value, rows.contains(where: { $0.id == id }) else { return }
        state = .loaded(rows.filter { $0.id != id })
        total = max(0, total - 1)
    }
}
