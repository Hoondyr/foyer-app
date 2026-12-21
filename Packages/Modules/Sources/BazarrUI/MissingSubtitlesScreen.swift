import BazarrCore
import Core
import SharedUI
import SwiftUI

/// What a Missing Subtitles row shows and does, for episodes or movies.
struct WantedRow: Identifiable, Sendable {
    let id: Int
    let title: String
    let detail: String?
    let missing: [BazarrLanguage]
    let item: BazarrItem
    let ref: MediaRef
}

/// Bazarr's wanted list for one Library section: rows open the item in that section, each can
/// be searched, and Search All searches everything Bazarr wants.
struct MissingSubtitlesScreen: View {
    let title: String
    let movies: Bool
    let client: any BazarrServicing
    let destination: @MainActor (MediaRef) -> AnyView

    @State private var list: WantedList<WantedRow>
    @Environment(FeedbackCenter.self) private var feedback

    init(title: String, movies: Bool, client: any BazarrServicing, destination: @escaping @MainActor (MediaRef) -> AnyView) {
        self.title = title
        self.movies = movies
        self.client = client
        self.destination = destination
        _list = State(initialValue: WantedList { (start: Int, length: Int) async throws(APIError) -> BazarrPage<WantedRow> in
            if movies {
                let page = try await client.wantedMovies(start: start, length: length)
                return BazarrPage(items: page.items.map {
                    WantedRow(id: $0.radarrID, title: $0.title, detail: nil, missing: $0.missing, item: .movie(radarrID: $0.radarrID), ref: .movie($0.radarrID))
                }, total: page.total)
            }
            let page = try await client.wantedEpisodes(start: start, length: length)
            return BazarrPage(items: page.items.map {
                WantedRow(id: $0.episodeID, title: $0.seriesTitle,
                          detail: [$0.episodeCode, $0.episodeTitle].compactMap { $0 }.joined(separator: " · "),
                          missing: $0.missing, item: .episode(seriesID: $0.seriesID, episodeID: $0.episodeID), ref: .series($0.seriesID))
            }, total: page.total)
        })
    }

    var body: some View {
        LoadableView(list.state, isEmpty: \.isEmpty, emptyTitle: "No Missing Subtitles", emptySystemImage: "captions.bubble",
                     retry: { await list.reload() }) { rows in
            List {
                ForEach(rows) { row in
                    rowView(row)
                        .task { if row.id == rows.last?.id { await list.loadMore() } }
                }
                if list.isLoadingMore {
                    HStack { Spacer(); ProgressView(); Spacer() }
                } else if let error = list.loadMoreError {
                    HStack {
                        Label("Couldn't load more: \(error.userMessage)", systemImage: "xmark.octagon.fill")
                            .foregroundStyle(.red).font(.callout)
                        Spacer()
                        Button("Try Again") { Task { await list.loadMore() } }.buttonStyle(.borderless)
                    }
                }
            }
        }
        .refreshable { await list.reload() }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if list.total > 0 {
                ToolbarItem(placement: .primaryAction) {
                    Button("Search All", systemImage: "magnifyingglass") { searchAll() }
                }
            }
        }
        .task {
            if case .idle = list.state { await list.reload() }
        }
    }

    private func rowView(_ row: WantedRow) -> some View {
        HStack {
            NavigationLink {
                destination(row.ref)
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.title).lineLimit(1)
                    if let detail = row.detail, !detail.isEmpty {
                        Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    EpisodeTagView(tags: row.missing.map { EpisodeTagView.Tag(text: $0.tag, isMissing: true) })
                }
            }
            Button("Search \(row.title)", systemImage: "magnifyingglass") { search(row) }
                .rowIconButton()
        }
        .contextMenu {
            Button("Search", systemImage: "magnifyingglass") { search(row) }
        }
    }

    private func search(_ row: WantedRow) {
        let label = row.detail.map { "\(row.title) \($0.components(separatedBy: " · ").first ?? "")" } ?? row.title
        Task {
            await feedback.subtitleSearch(
                "Searching subtitles for \(label)…",
                notFound: "No subtitles found for \(label)",
                success: "Downloaded subtitles for \(label)"
            ) { () async throws(APIError) -> SearchOutcome in
                try await client.searchMissing(row.item)
                // Bazarr queues the search: follow the item until it changes or the queue is empty.
                var stillMissing = row.missing
                let result = try await SearchSettle.wait(pause: SearchSettle.sleep, isDone: { () async throws(APIError) -> Bool in
                    switch row.item {
                    case let .movie(radarrID):
                        stillMissing = try await client.movie(radarrID: radarrID)?.missing ?? []
                    case let .episode(_, episodeID):
                        stillMissing = try await client.episode(id: episodeID)?.state.missing ?? []
                    }
                    return stillMissing.isEmpty
                }, isIdle: { () async throws(APIError) -> Bool in try await client.busyJobs() == 0 })
                if stillMissing.isEmpty { list.remove(row.id) }
                if stillMissing.count < row.missing.count { return .found }
                return result == .gaveUp ? .stillSearching : .notFound
            }
        }
    }

    private func searchAll() {
        Task {
            feedback.begin("Searching for all missing subtitles…")
            do throws(APIError) {
                try await client.searchAllWanted(movies: movies)
                feedback.succeed("Search finished")
            } catch .cancelled {
                feedback.dismiss()
            } catch .timedOut {
                feedback.stillSearching()
            } catch {
                feedback.fail(error)
            }
            await list.reload()
        }
    }
}
