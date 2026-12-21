import Core
import LibraryManagerCore
import SharedUI
import SwiftUI

/// What a screen hands to `.sheet(item:)` to open interactive search.
public struct ReleaseSearchRequest: Identifiable {
    public let id = UUID()
    public let search: any ReleaseSearching

    public init(_ search: any ReleaseSearching) {
        self.search = search
    }
}

/// Manual search: every release the server finds, as cards, with filters, sorting and grab.
public struct InteractiveSearchScreen: View {
    let search: any ReleaseSearching

    @Environment(FeedbackCenter.self) private var feedback
    @Environment(\.dismiss) private var dismiss
    @State private var state: Loadable<ReleaseList> = .idle
    @State private var filter = ReleaseFilter.none
    @State private var sortField = ReleaseSortField.standard
    @State private var descending = true
    @State private var showFilters = false
    @State private var confirmRejected: Release?
    @State private var grabs = GrabTracker()

    public init(search: any ReleaseSearching) {
        self.search = search
    }

    public var body: some View {
        NavigationStack {
            content
                .navigationTitle(search.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { toolbar }
                .feedbackBanner()
        }
        .task {
            feedback.selection()
            guard case .idle = state else { return }
            await load()
        }
        .sheet(isPresented: $showFilters) {
            if let list = state.value {
                ReleaseFilterSheet(list: list, filter: $filter)
                    .presentationDetents([.medium, .large])
            }
        }
        .onChange(of: filter) { feedback.selection() }
        .onChange(of: sortField) { feedback.selection() }
        .onChange(of: descending) { feedback.selection() }
    }

    @ViewBuilder private var content: some View {
        switch state {
        case .idle, .loading(previous: .none):
            VStack(spacing: 12) {
                ProgressView()
                Text("Searching indexers…").foregroundStyle(.secondary)
                Text("This can take up to a minute.").font(.caption).foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let error, previous: .none):
            ContentUnavailableView {
                Label("Search Failed", systemImage: "exclamationmark.triangle")
            } description: {
                Text(error.userMessage)
            } actions: {
                Button("Try Again") { Task { await load() } }
            }
        default:
            if let list = state.value { results(list) }
        }
    }

    private func results(_ list: ReleaseList) -> some View {
        let shown = list.visible(filter: filter, sortField: sortField, descending: descending)
        return List {
            ForEach(shown) { release in
                Section {
                    ReleaseCard(
                        release: release,
                        bitrateMbps: list.bitrateMbps(release),
                        showsLanguages: search.showsLanguages,
                        kbps: search.bitrateInKbps,
                        grabState: grabs.state(release.id),
                        grab: { Task { await grab(release, confirmed: false) } }
                    )
                    // Hung on the card, so the question points at the release it grabs.
                    .confirmation("Grab a rejected release?", for: release, pending: $confirmRejected) { release in
                        Button("Grab Anyway") { Task { await grab(release, confirmed: true) } }
                        Button("Cancel", role: .cancel) {}
                    } message: { release in
                        Text(release.rejections.joined(separator: "\n"))
                    }
                } header: {
                    // The count rides on the first card's header instead of its own empty section.
                    if release.id == shown.first?.id {
                        Text(summary(shown: shown.count, list: list))
                            .textCase(nil)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(12)
        .contentMargins(.top, 4, for: .scrollContent)
        .refreshable { await load() }
        .overlay {
            switch ReleaseList.emptyReason(filtered: shown, all: list.releases) {
            case .noResults:
                ContentUnavailableView {
                    Label("No Results", systemImage: "magnifyingglass")
                } description: {
                    Text("No indexer returned a release for \(search.title).")
                } actions: {
                    Button("Search Again") { Task { await load() } }
                }
            case .noMatches:
                ContentUnavailableView {
                    Label("No Releases Match These Filters", systemImage: "line.3.horizontal.decrease.circle")
                } actions: {
                    Button("Clear Filters") { filter = .none }
                }
            case nil:
                EmptyView()
            }
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .confirmationAction) {
            Button("Done") { dismiss() }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Menu("Sort", systemImage: "arrow.up.arrow.down") {
                Picker("Sort By", selection: Binding(
                    get: { sortField },
                    set: { field in
                        sortField = field
                        descending = field.defaultDescending
                    }
                )) {
                    ForEach(ReleaseSortField.allCases) { Text($0.title).tag($0) }
                }
                Divider()
                Picker("Order", selection: $descending) {
                    Label("Descending", systemImage: "arrow.down").tag(true)
                    Label("Ascending", systemImage: "arrow.up").tag(false)
                }
            }
            .disabled(state.value == nil)
            Button {
                showFilters = true
            } label: {
                Label("Filter", systemImage: filter.activeCount > 0
                      ? "line.3.horizontal.decrease.circle.fill"
                      : "line.3.horizontal.decrease.circle")
            }
            .badge(filter.activeCount)
            .disabled(state.value == nil)
        }
    }

    private func summary(shown: Int, list: ReleaseList) -> String {
        let rejected = list.rejectedCount > 0 ? ", \(list.rejectedCount) rejected" : ""
        if shown == list.totalCount { return "\(list.totalCount) releases\(rejected)" }
        return "Showing \(shown) of \(list.totalCount) releases\(rejected)"
    }

    private func load() async {
        let previous = state.value
        state = .loading(previous: previous)
        do throws(APIError) {
            let releases = try await search.search()
            state = .loaded(ReleaseList(releases: releases, runtimeMinutes: search.runtimeMinutes, seasonEpisodeCount: search.seasonEpisodeCount))
        } catch {
            state = error == .cancelled || Task.isCancelled ? .restoring(previous) : .failed(error, previous: previous)
        }
    }

    private func grab(_ release: Release, confirmed: Bool) async {
        guard grabs.state(release.id) == .idle else { return }
        if release.rejected, !confirmed {
            feedback.tap()
            confirmRejected = release
            return
        }
        guard grabs.begin(release.id) else { return }
        let ok = await feedback.run("Grabbing \(release.qualityName)…", success: "Sent to download client") { () async throws(APIError) in
            try await search.grab(release)
        }
        grabs.finish(release.id, succeeded: ok)
    }
}
