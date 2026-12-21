import Core
import LibraryManagerCore
import SharedUI
import SwiftUI

/// The last row of a Missing list: a spinner that loads the next page as it scrolls into
/// view, or a Retry when that page failed.
public struct MissingPagingRow<Item: Identifiable & Sendable>: View where Item.ID == Int {
    let list: MissingList<Item>

    public init(list: MissingList<Item>) {
        self.list = list
    }

    public var body: some View {
        if let error = list.loadMoreError {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(list.loadMoreTitle).font(.subheadline)
                    Text(error.userMessage).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer()
                Button("Try Again") { Task { await list.loadMore() } }
                    .buttonStyle(.borderless)
            }
        } else if list.hasMore {
            ProgressView()
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
                // Runs again after each page and each reload, in case the end is still on screen.
                .task(id: "\(list.reloads)-\(list.pageLoads)-\(list.state.value?.count ?? 0)") { await list.loadMore() }
        }
    }
}

/// "24 episodes", "1 movie".
public func missingCount(_ count: Int, singular: String, plural: String) -> String {
    count == 1 ? "1 \(singular)" : "\(count) \(plural)"
}
