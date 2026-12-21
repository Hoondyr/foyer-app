import Foundation
import Observation

/// The history of one series, movie or episode, shown newest first.
@MainActor
@Observable
public final class ItemHistoryModel {
    public static let previewCount = 5

    public private(set) var state: Loadable<[HistoryItem]> = .idle

    @ObservationIgnored private let loader: @Sendable () async throws(APIError) -> [HistoryItem]
    @ObservationIgnored private let marker: @Sendable (HistoryItem) async throws(APIError) -> Void

    public init(
        load: @escaping @Sendable () async throws(APIError) -> [HistoryItem],
        markFailed: @escaping @Sendable (HistoryItem) async throws(APIError) -> Void
    ) {
        loader = load
        marker = markFailed
    }

    /// The latest few, for a detail screen's History section.
    public var preview: [HistoryItem] { Array((state.value ?? []).prefix(Self.previewCount)) }

    public var hasMoreThanPreview: Bool { (state.value?.count ?? 0) > Self.previewCount }

    public func load() async {
        let previous = state.value
        state = .loading(previous: previous)
        do throws(APIError) {
            let items = try await loader()
            state = .loaded(items.sorted { $0.date != $1.date ? $0.date > $1.date : $0.id < $1.id })
        } catch {
            state = error == .cancelled || Task.isCancelled ? .restoring(previous) : .failed(error, previous: previous)
        }
    }

    public func markFailed(_ item: HistoryItem) async throws(APIError) {
        // Only grabs can be marked as failed; the servers do the same check.
        guard item.event.canMarkFailed else { return }
        try await marker(item)
        await load()
    }
}
