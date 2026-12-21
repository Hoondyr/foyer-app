import Core
import SwiftUI

/// The whole history of one series, movie or episode.
public struct ItemHistoryScreen: View {
    let title: String
    let scope: HistoryRowScope
    let model: ItemHistoryModel
    @State private var selected: HistoryItem?
    @State private var pendingFailure: HistoryItem?

    public init(title: String, scope: HistoryRowScope, model: ItemHistoryModel) {
        self.title = title
        self.scope = scope
        self.model = model
    }

    public var body: some View {
        LoadableView(model.state, isEmpty: \.isEmpty, emptyTitle: "No History", emptySystemImage: "clock.arrow.circlepath", retry: { await model.load() }) { items in
            List(items) { item in
                HistoryRowButton(item: item, scope: scope, select: { selected = $0 }, markFailed: { pendingFailure = $0 })
            }
            .listStyle(.plain)
        }
        // Outside the list so an empty history can be pulled to refresh too.
        .refreshable { await model.load() }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if case .idle = model.state { await model.load() }
        }
        .historyInteractions(selected: $selected, pendingFailure: $pendingFailure) { (item: HistoryItem) async throws(APIError) -> Void in
            try await model.markFailed(item)
        }
    }
}

/// The History section on a series or movie screen: the latest few events and Show All.
public struct HistorySection: View {
    let model: ItemHistoryModel
    let scope: HistoryRowScope
    let allTitle: String
    @Binding var selected: HistoryItem?
    @Binding var pendingFailure: HistoryItem?

    public init(model: ItemHistoryModel, scope: HistoryRowScope, allTitle: String, selected: Binding<HistoryItem?>, pendingFailure: Binding<HistoryItem?>) {
        self.model = model
        self.scope = scope
        self.allTitle = allTitle
        _selected = selected
        _pendingFailure = pendingFailure
    }

    public var body: some View {
        Section("History") {
            switch model.state {
            case .idle, .loading(.none):
                ProgressView()
                    .frame(maxWidth: .infinity)
            case let .failed(error, .none):
                VStack(alignment: .leading, spacing: 6) {
                    Text("Couldn't load history: \(error.userMessage)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button("Try Again") { Task { await model.load() } }
                        .font(.footnote.weight(.semibold))
                }
            default:
                if model.preview.isEmpty {
                    Text("No history yet")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(model.preview) { item in
                        HistoryRowButton(item: item, scope: scope, select: { selected = $0 }, markFailed: { pendingFailure = $0 })
                    }
                    if model.hasMoreThanPreview {
                        NavigationLink("Show All") {
                            ItemHistoryScreen(title: allTitle, scope: scope, model: model)
                        }
                    }
                }
            }
        }
    }
}
