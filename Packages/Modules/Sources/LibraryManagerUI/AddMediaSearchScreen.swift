import Core
import LibraryManagerCore
import SharedUI
import SwiftUI

/// Search-as-you-type for new titles. Typing is debounced; each result opens `detail`.
public struct AddMediaSearchScreen<Result: Identifiable & Sendable, Row: View, Detail: View>: View {
    private let prompt: String
    private let search: @Sendable (String) async throws(APIError) -> [Result]
    private let isInLibrary: (Result) -> Bool
    private let row: (Result) -> Row
    private let detail: (Result) -> Detail

    @State private var query = ""
    @State private var results: [Result] = []
    @State private var isSearching = false
    @State private var error: APIError?

    public init(
        prompt: String,
        search: @escaping @Sendable (String) async throws(APIError) -> [Result],
        isInLibrary: @escaping (Result) -> Bool,
        @ViewBuilder row: @escaping (Result) -> Row,
        @ViewBuilder detail: @escaping (Result) -> Detail
    ) {
        self.prompt = prompt
        self.search = search
        self.isInLibrary = isInLibrary
        self.row = row
        self.detail = detail
    }

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    public var body: some View {
        List(results) { result in
            if isInLibrary(result) {
                row(result)
            } else {
                NavigationLink { detail(result) } label: { row(result) }
            }
        }
        .listStyle(.plain)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: prompt)
        .overlay {
            if isSearching, results.isEmpty {
                ProgressView()
            } else if let error {
                ContentUnavailableView("Search Failed", systemImage: "exclamationmark.triangle", description: Text(error.userMessage))
            } else if trimmed.isEmpty {
                ContentUnavailableView(prompt, systemImage: "magnifyingglass")
            } else if results.isEmpty, !isSearching {
                ContentUnavailableView.search(text: trimmed)
            }
        }
        .task(id: trimmed) {
            guard !trimmed.isEmpty else {
                results = []
                error = nil
                return
            }
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            isSearching = true
            defer { isSearching = false }
            do throws(APIError) {
                let found = try await search(trimmed)
                guard !Task.isCancelled else { return }
                results = found
                error = nil
            } catch {
                guard error != .cancelled else { return }
                self.error = error
            }
        }
    }
}

/// One search result: poster, title, year, overview and an "In Library" badge.
public struct SearchResultRow: View {
    private let title: String
    private let year: Int?
    private let overview: String?
    private let poster: ImageSource?
    private let inLibrary: Bool

    public init(title: String, year: Int?, overview: String?, poster: ImageSource?, inLibrary: Bool) {
        self.title = title
        self.year = year
        self.overview = overview
        self.poster = poster
        self.inLibrary = inLibrary
    }

    public var body: some View {
        HStack(alignment: .top, spacing: 12) {
            PosterView(source: poster, width: 54)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).font(.headline).lineLimit(2)
                    if let year { Text(String(year)).foregroundStyle(.secondary) }
                }
                if inLibrary {
                    Label("In Library", systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.green)
                }
                if let overview {
                    Text(overview).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                }
            }
        }
        .padding(.vertical, 2)
    }
}

/// The top of an add screen: poster, title, year and overview.
public struct AddMediaHeader: View {
    private let title: String
    private let year: Int?
    private let overview: String?
    private let poster: ImageSource?

    public init(title: String, year: Int?, overview: String?, poster: ImageSource?) {
        self.title = title
        self.year = year
        self.overview = overview
        self.poster = poster
    }

    public var body: some View {
        HStack(alignment: .top, spacing: 14) {
            PosterView(source: poster, width: 90)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.title3.bold())
                if let year { Text(String(year)).foregroundStyle(.secondary) }
                if let overview { Text(overview).font(.footnote).lineLimit(6) }
            }
        }
        .padding(.vertical, 4)
    }
}
