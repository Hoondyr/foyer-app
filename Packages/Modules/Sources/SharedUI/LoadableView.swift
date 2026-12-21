import Core
import SwiftUI

/// Shows a `Loadable` the same way everywhere: a spinner only on first load, a retryable
/// error when there is nothing to show, an empty state, or the content with an inline
/// banner when a refresh failed but older data is still on screen.
public struct LoadableView<Value: Sendable, Content: View>: View {
    private let state: Loadable<Value>
    private let isEmpty: (Value) -> Bool
    private let emptyTitle: String
    private let emptySystemImage: String
    private let retry: @MainActor () async -> Void
    private let content: (Value) -> Content

    public init(
        _ state: Loadable<Value>,
        isEmpty: @escaping (Value) -> Bool,
        emptyTitle: String,
        emptySystemImage: String = "tray",
        retry: @escaping @MainActor () async -> Void,
        @ViewBuilder content: @escaping (Value) -> Content
    ) {
        self.state = state
        self.isEmpty = isEmpty
        self.emptyTitle = emptyTitle
        self.emptySystemImage = emptySystemImage
        self.retry = retry
        self.content = content
    }

    public var body: some View {
        switch state {
        case .idle, .loading(.none):
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case let .failed(error, .none):
            ContentUnavailableView {
                Label("Couldn't Load", systemImage: "exclamationmark.triangle")
            } description: {
                Text(error.userMessage)
            } actions: {
                Button("Try Again") { Task { await retry() } }
                    .buttonStyle(.borderedProminent)
            }
        case let .loading(.some(value)), let .loaded(value), let .failed(_, .some(value)):
            if isEmpty(value) {
                // In a scroll view so a pull to refresh on the screen still works when it's empty.
                ScrollView {
                    ContentUnavailableView(emptyTitle, systemImage: emptySystemImage)
                        .containerRelativeFrame([.horizontal, .vertical])
                }
            } else {
                content(value)
                    .safeAreaInset(edge: .top, spacing: 0) {
                        if case let .failed(error, _) = state {
                            ErrorBanner(message: error.userMessage)
                        }
                    }
            }
        }
    }
}

/// A compact, non-blocking error line shown above content.
public struct ErrorBanner: View {
    private let message: String

    public init(message: String) {
        self.message = message
    }

    public var body: some View {
        Label(message, systemImage: "exclamationmark.triangle.fill")
            .font(.footnote.weight(.medium))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            // A plain style background stretches into the safe area under the navigation bar.
            .background(.red.gradient, ignoresSafeAreaEdges: [])
    }
}
