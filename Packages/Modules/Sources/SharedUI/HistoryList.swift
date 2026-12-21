import Core
import SwiftUI

/// Every server's history, newest first, loading more as the end scrolls into view.
struct HistoryList<Header: View>: View {
    let feed: HistoryFeed
    var filter: HistoryFilter = .all
    @ViewBuilder let header: Header
    @State private var selected: HistoryItem?
    @State private var pendingFailure: HistoryItem?

    var body: some View {
        List {
            header
            if !feed.failures.isEmpty {
                FailureBanner(failures: feed.failures)
                    .listRowInsets(EdgeInsets())
            }
            ForEach(feed.items) { item in
                HistoryRowButton(item: item, scope: .all, select: { selected = $0 }, markFailed: { pendingFailure = $0 })
            }
            if feed.hasLoaded, feed.hasMore {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                    // Runs again after each page, in case the end is still on screen.
                    .task(id: "\(feed.pageLoads)-\(feed.items.count)") { await feed.loadMore() }
            }
        }
        .listStyle(.plain)
        .overlay {
            if !feed.hasLoaded {
                ProgressView()
            } else if feed.items.isEmpty, !feed.hasMore {
                Group {
                    if filter == .all {
                        ContentUnavailableView("No History", systemImage: "clock.arrow.circlepath")
                    } else {
                        ContentUnavailableView(
                            FilterEmptyText.title,
                            systemImage: "line.3.horizontal.decrease.circle",
                            description: Text(FilterEmptyText.description(items: "history events", filter: filter.title))
                        )
                    }
                }
                // Lets taps reach the switch at the top of the list.
                .allowsHitTesting(false)
            }
        }
        .refreshable { await feed.reload() }
        .historyInteractions(selected: $selected, pendingFailure: $pendingFailure) { (item: HistoryItem) async throws(APIError) -> Void in
            try await feed.markFailed(item)
        }
    }
}
