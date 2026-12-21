import Core
import Foundation
import Observation

/// The Discover page: Trending, paged, narrowed to movies or shows, and a search that
/// replaces it while there is a query. An older search's answer never replaces a newer one.
@MainActor
@Observable
public final class SeerrDiscoverModel {
    public private(set) var trending: Loadable<[SeerrTitle]> = .idle
    /// Nil while the query is blank, so Trending shows.
    public private(set) var results: Loadable<[SeerrTitle]>?
    public var type: SeerrMediaType?
    public var query = ""
    /// Seerr's image proxy is off, so posters can't load.
    public private(set) var showsImageHint = false

    @ObservationIgnored public let server: SeerrServer
    @ObservationIgnored private let debounce: Duration
    @ObservationIgnored private var trendingPage = 0
    /// Counts finished "load more" pages, so the screen's bottom spinner asks again after each one.
    public private(set) var pageLoads = 0
    private var trendingHasMore = false
    @ObservationIgnored private var resultsPage = 0
    /// A page is on its way. The more-flags stay up meanwhile: dropping them would take the
    /// screen's spinner away, which cancels its task and with it the page being fetched.
    @ObservationIgnored private var loadingMoreTrending = false
    @ObservationIgnored private var loadingMoreResults = false
    private var resultsHasMore = false
    @ObservationIgnored private var searchGeneration = 0
    @ObservationIgnored private var trendingGeneration = 0
    @ObservationIgnored private var allResults: [SeerrTitle] = []

    public init(server: SeerrServer, debounce: Duration = .milliseconds(350)) {
        self.server = server
        self.debounce = debounce
    }

    /// The search results narrowed to the chosen type, or nil with no query.
    public var shownResults: [SeerrTitle]? {
        guard let results else { return nil }
        let all = results.value ?? []
        return type.map { type in all.filter { $0.id.type == type } } ?? all
    }

    public func checkImages() async {
        let client = server.client
        if case let .success(caches) = await SeerrServer.result({ () throws(APIError) in try await client.cachesImages() }) {
            showsImageHint = !caches
        }
    }

    public func setType(_ type: SeerrMediaType?) async {
        guard type != self.type else { return }
        self.type = type
        trending = .loading(previous: nil)
        await loadTrending()
    }

    public func loadTrending() async {
        trendingGeneration += 1
        let mine = trendingGeneration
        let previous = trending.value
        trending = .loading(previous: previous)
        let (client, type) = (server.client, self.type)
        let result = await SeerrServer.result { () throws(APIError) in try await client.trending(page: 1, type: type) }
        guard mine == trendingGeneration else { return }
        switch result {
        case let .success(page):
            trendingPage = 1
            trendingHasMore = page.hasMore
            trending = .loaded(Self.unique(page.results))
        case .failure(.cancelled):
            trending = .restoring(previous)
        case let .failure(error):
            trending = .failed(error, previous: previous)
        }
    }

    public var canLoadMoreTrending: Bool { trendingHasMore }

    public func loadMoreTrending() async {
        guard trendingHasMore, !loadingMoreTrending, case let .loaded(current) = trending else { return }
        let mine = trendingGeneration
        let (client, type, next) = (server.client, self.type, trendingPage + 1)
        loadingMoreTrending = true
        let result = await SeerrServer.result { () throws(APIError) in try await client.trending(page: next, type: type) }
        loadingMoreTrending = false
        guard mine == trendingGeneration else { return }
        guard case let .success(page) = result else {
            // A cancelled page is asked again when the spinner shows; a failed one stops paging.
            if case .failure(.cancelled) = result {} else { trendingHasMore = false }
            return
        }
        trendingPage = next
        trendingHasMore = page.hasMore
        trending = .loaded(Self.unique(current + page.results))
        pageLoads += 1
    }

    /// Searches for `query` after the debounce; a blank query clears the results.
    public func search() async {
        searchGeneration += 1
        let mine = searchGeneration
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            results = nil
            allResults = []
            return
        }
        if debounce > .zero {
            try? await Task.sleep(for: debounce)
            guard mine == searchGeneration, !Task.isCancelled else { return }
        }
        let previous = results?.value
        results = .loading(previous: previous)
        let client = server.client
        let result = await SeerrServer.result { () throws(APIError) in try await client.search(text, page: 1) }
        guard mine == searchGeneration else { return }
        switch result {
        case let .success(page):
            resultsPage = 1
            resultsHasMore = page.hasMore
            allResults = Self.unique(page.results)
            results = .loaded(allResults)
        case .failure(.cancelled):
            results = previous.map { .loaded($0) }
        case let .failure(error):
            results = .failed(error, previous: previous)
        }
    }

    public var canLoadMoreResults: Bool { resultsHasMore }

    public func loadMoreResults() async {
        guard resultsHasMore, !loadingMoreResults else { return }
        let mine = searchGeneration
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let (client, next) = (server.client, resultsPage + 1)
        loadingMoreResults = true
        let result = await SeerrServer.result { () throws(APIError) in try await client.search(text, page: next) }
        loadingMoreResults = false
        guard mine == searchGeneration else { return }
        guard case let .success(page) = result else {
            if case .failure(.cancelled) = result {} else { resultsHasMore = false }
            return
        }
        resultsPage = next
        resultsHasMore = page.hasMore
        allResults = Self.unique(allResults + page.results)
        results = .loaded(allResults)
        pageLoads += 1
    }

    /// A title shown once, at its first place.
    static func unique(_ titles: [SeerrTitle]) -> [SeerrTitle] {
        var seen = Set<SeerrTitleID>()
        return titles.filter { seen.insert($0.id).inserted }
    }
}
