import Core
import Foundation
import Testing
@testable import SeerrCore

@MainActor
@Suite struct SeerrRequestsModelTests {
    func server(_ tag: ServerTag, _ fake: FakeSeerr) -> SeerrServer { SeerrServer(tag: tag, baseURL: baseA, client: fake) }

    @Test func mergesServersNewestFirst() async {
        let a = FakeSeerr(), b = FakeSeerr()
        await a.set(requests: [movieRequest(1, at: 10), movieRequest(2, at: 30)])
        await b.set(requests: [movieRequest(1, at: 20)])
        let model = SeerrRequestsModel(servers: [server(serverA, a), server(serverB, b)])
        await model.load()
        let rows = model.state.value ?? []
        #expect(rows.map(\.request.id) == [2, 1, 1])
        #expect(rows.map(\.server) == [serverA, serverB, serverA])
        #expect(model.pendingTotal == 3)
    }

    @Test func oneServerDownStillShowsOther() async {
        let a = FakeSeerr(), b = FakeSeerr()
        await a.set(requests: [movieRequest(1, at: 10)])
        await b.set(failure: .unreachable(""))
        let model = SeerrRequestsModel(servers: [server(serverA, a), server(serverB, b)])
        await model.load()
        #expect(model.state.value?.map(\.request.id) == [1])
        #expect(model.failures.map(\.server) == [serverB])
        if case .failed = model.state { Issue.record("one answering server keeps the list") }
    }

    @Test func everyServerDownFails() async {
        let a = FakeSeerr()
        await a.set(failure: .unauthorized)
        let model = SeerrRequestsModel(servers: [server(serverA, a)])
        await model.load()
        guard case .failed(.unauthorized, _) = model.state else {
            Issue.record("expected failure, got \(model.state)")
            return
        }
    }

    @Test func titleLookupFailureKeepsRow() async {
        let a = FakeSeerr()
        await a.set(requests: [movieRequest(1, at: 10)])
        await a.set(titleFailure: .server(status: 500, message: nil))
        let model = SeerrRequestsModel(servers: [server(serverA, a)])
        await model.load()
        #expect(model.state.value?.count == 1)
        #expect(model.state.value?.first?.title == nil)
        #expect(model.state.value?.first?.name == "Unknown title")
    }

    @Test func titlesLookedUpOncePerTitle() async {
        let a = FakeSeerr()
        await a.set(requests: [movieRequest(1, tmdb: 7, at: 10), movieRequest(2, tmdb: 7, status: .pending, at: 20)])
        await a.set(titles: [movie(7, "Dune")])
        let model = SeerrRequestsModel(servers: [server(serverA, a)])
        await model.load()
        #expect(model.state.value?.map(\.name) == ["Dune", "Dune"])
        #expect(await a.calls.filter { $0.hasPrefix("title") }.count == 1)
        await model.load()
        #expect(await a.calls.filter { $0.hasPrefix("title") }.count == 1)
    }

    @Test func approveRemovesFromPending() async {
        let a = FakeSeerr()
        await a.set(requests: [movieRequest(1, at: 10), movieRequest(2, at: 20)])
        await a.set(titles: [movie(100, "Dune")])
        let model = SeerrRequestsModel(servers: [server(serverA, a)])
        await model.load()
        let row = model.state.value!.first { $0.request.id == 1 }!
        #expect(await model.approve(row) == .done("Approved Dune"))
        #expect(model.state.value?.map(\.request.id) == [2])
        #expect(model.pendingTotal == 1)
        #expect(model.busy.isEmpty)
    }

    @Test func approveOnAllFilterUpdatesStatus() async {
        let a = FakeSeerr()
        await a.set(requests: [movieRequest(1, at: 10)])
        let model = SeerrRequestsModel(servers: [server(serverA, a)], filter: .all)
        await model.load()
        _ = await model.decline(model.state.value![0])
        #expect(model.state.value?.first?.request.status == .declined)
        #expect(model.pendingTotal == 0)
    }

    @Test func failedApproveReloadsAndSaysWhy() async {
        let a = FakeSeerr()
        await a.set(requests: [movieRequest(1, at: 10)])
        let model = SeerrRequestsModel(servers: [server(serverA, a)])
        await model.load()
        await a.set(writeFailure: .server(status: 400, message: "Request is not pending"))
        let before = await a.calls.filter { $0.hasPrefix("requests") }.count
        #expect(await model.approve(model.state.value![0]) == .failed("Request is not pending"))
        #expect(await a.calls.filter { $0.hasPrefix("requests") }.count == before + 1)
        #expect(model.state.value?.count == 1)
    }

    @Test func deleteRemovesRowOnAnyFilter() async {
        let a = FakeSeerr()
        await a.set(requests: [movieRequest(1, status: .approved, at: 10)])
        let model = SeerrRequestsModel(servers: [server(serverA, a)], filter: .all)
        await model.load()
        #expect(await model.delete(model.state.value![0]) == .done("Deleted request for Unknown title"))
        #expect(model.state.value?.isEmpty == true)
    }

    @Test func pagingMergesWithoutReorderingShownRows() async {
        let a = FakeSeerr(), b = FakeSeerr()
        // A has four newest-first rows at 40, 30, 20, 10; B one at 25.
        await a.set(requests: [movieRequest(1, at: 10), movieRequest(2, at: 20), movieRequest(3, at: 30), movieRequest(4, at: 40)])
        await b.set(requests: [movieRequest(9, at: 25)])
        let model = SeerrRequestsModel(servers: [server(serverA, a), server(serverB, b)], pageSize: 2)
        await model.load()
        // A's page reaches 30 and has more, so B's 25 waits.
        #expect(model.state.value?.map(\.request.id) == [4, 3])
        #expect(model.canLoadMore)
        await model.loadMore()
        #expect(model.state.value?.map(\.request.id) == [4, 3, 9, 2, 1])
        #expect(!model.canLoadMore)
        #expect(model.pageLoads == 1)
    }

    @Test func cancelledLoadRestores() async {
        let a = FakeSeerr()
        await a.set(requests: [movieRequest(1, at: 10)])
        let model = SeerrRequestsModel(servers: [server(serverA, a)])
        await model.load()
        await a.set(holdRequests: true)
        let task = Task { await model.load() }
        while await a.heldCount == 0 { await Task.yield() }
        task.cancel()
        await a.set(failure: .cancelled)
        await a.releaseHeld()
        await task.value
        #expect(model.state.value?.map(\.request.id) == [1])
        if case .failed = model.state { Issue.record("a cancelled load isn't a failure") }
        #expect(model.failures.isEmpty)
    }

    @Test func approvingTheShownRowsRefillsFromLaterPages() async {
        let a = FakeSeerr()
        await a.set(requests: (1...4).map { movieRequest($0, at: $0 * 10) })
        let model = SeerrRequestsModel(servers: [server(serverA, a)], pageSize: 3)
        await model.load()
        #expect(model.state.value?.map(\.request.id) == [4, 3, 2])
        for _ in 0..<3 { _ = await model.approve(model.state.value![0]) }
        #expect(model.state.value?.map(\.request.id) == [1])
        #expect(model.pendingTotal == 1)
    }

    @Test func secondTapWhileBusyIsIgnored() async {
        let a = FakeSeerr()
        await a.set(requests: [movieRequest(1, at: 10)])
        let model = SeerrRequestsModel(servers: [server(serverA, a)])
        await model.load()
        let row = model.state.value![0]
        async let first = model.approve(row)
        async let second = model.approve(row)
        let results = await [first, second]
        #expect(results.contains(.cancelled))
        #expect(await a.calls.filter { $0.hasPrefix("approve") }.count == 1)
    }

    @Test func noPageWhileReloading() async {
        let a = FakeSeerr()
        await a.set(requests: (1...4).map { movieRequest($0, at: $0 * 10) })
        let model = SeerrRequestsModel(servers: [server(serverA, a)], pageSize: 2)
        await model.load()
        await a.set(holdRequests: true)
        let reload = Task { await model.load() }
        while await a.heldCount == 0 { await Task.yield() }
        await model.loadMore()
        #expect(await a.calls.filter { $0.hasPrefix("requests") }.count == 2)
        await a.releaseHeld()
        await reload.value
        #expect(model.state.value?.map(\.request.id) == [4, 3])
    }

    @Test func kindLineNamesSeasons() {
        let tv = SeerrRequest(id: 1, status: .pending, type: .tv, seasons: [1, 2])
        #expect(SeerrRequestRow(server: serverA, baseURL: baseA, request: tv, title: nil).kindLine == "Seasons 1, 2")
        let one = SeerrRequest(id: 2, status: .pending, type: .tv, seasons: [3])
        #expect(SeerrRequestRow(server: serverA, baseURL: baseA, request: one, title: nil).kindLine == "Season 3")
        #expect(SeerrRequestRow(server: serverA, baseURL: baseA, request: movieRequest(3, at: 0), title: nil).kindLine == "Movie")
    }
}

@MainActor
@Suite struct SeerrDiscoverModelTests {
    func model(_ fake: FakeSeerr) -> SeerrDiscoverModel {
        SeerrDiscoverModel(server: SeerrServer(tag: serverA, baseURL: baseA, client: fake), debounce: .zero)
    }

    @Test func trendingPagesAndDedupes() async {
        let fake = FakeSeerr()
        await fake.set(trending: 1, SeerrPage(page: 1, pages: 2, total: 3, results: [movie(1, "One"), movie(2, "Two")]))
        await fake.set(trending: 2, SeerrPage(page: 2, pages: 2, total: 3, results: [movie(2, "Two"), movie(3, "Three")]))
        let discover = model(fake)
        await discover.loadTrending()
        #expect(discover.canLoadMoreTrending)
        await discover.loadMoreTrending()
        #expect(discover.trending.value?.map(\.name) == ["One", "Two", "Three"])
        #expect(!discover.canLoadMoreTrending)
    }

    /// The screen's bottom spinner is keyed by pageLoads, so every page must bump it,
    /// or only the second page would ever load.
    @Test func everyPageBumpsPageLoads() async {
        let fake = FakeSeerr()
        for page in 1...3 {
            await fake.set(trending: page, SeerrPage(page: page, pages: 3, total: 6, results: [movie(page * 10, "A\(page)"), movie(page * 10 + 1, "B\(page)")]))
        }
        await fake.set(search: "dune", SeerrPage(page: 1, pages: 2, total: 2, results: [movie(1, "Dune")]))
        let discover = model(fake)
        await discover.loadTrending()
        #expect(discover.pageLoads == 0)
        await discover.loadMoreTrending()
        #expect(discover.pageLoads == 1)
        #expect(discover.canLoadMoreTrending)
        await discover.loadMoreTrending()
        #expect(discover.pageLoads == 2)
        #expect(discover.trending.value?.count == 6)
        #expect(!discover.canLoadMoreTrending)
        discover.query = "dune"
        await discover.search()
        #expect(discover.canLoadMoreResults)
        await discover.loadMoreResults()
        #expect(discover.pageLoads == 3)
    }

    /// The flag behind the spinner stays up while a page loads (taking the spinner away
    /// cancelled the page), and a failed page stops paging.
    @Test func moreStaysWhileLoadingAndFailureStops() async {
        let fake = FakeSeerr()
        await fake.set(trending: 1, SeerrPage(page: 1, pages: 3, total: 6, results: [movie(1, "One")]))
        let discover = model(fake)
        await discover.loadTrending()
        await fake.set(failure: .timedOut)
        await discover.loadMoreTrending()
        #expect(!discover.canLoadMoreTrending)
        #expect(discover.pageLoads == 0)
        #expect(discover.trending.value?.map(\.name) == ["One"])
    }

    @Test func typeFilterReloadsTrending() async {
        let fake = FakeSeerr()
        let show = SeerrTitle(id: SeerrTitleID(type: .tv, tmdbId: 5), name: "Show")
        await fake.set(trending: 1, SeerrPage(page: 1, pages: 1, total: 2, results: [movie(1, "One"), show]))
        let discover = model(fake)
        await discover.loadTrending()
        await discover.setType(.tv)
        #expect(await fake.calls.last == "trending 1 tv")
        #expect(discover.trending.value?.map(\.name) == ["Show"])
    }

    @Test func typeChangeDuringSearchReloadsTrending() async {
        let fake = FakeSeerr()
        let show = SeerrTitle(id: SeerrTitleID(type: .tv, tmdbId: 5), name: "Show")
        await fake.set(trending: 1, SeerrPage(page: 1, pages: 1, total: 2, results: [movie(1, "One"), show]))
        await fake.set(search: "x", SeerrPage(page: 1, pages: 1, total: 1, results: [movie(1, "One")]))
        let discover = model(fake)
        await discover.loadTrending()
        discover.query = "x"
        await discover.search()
        await discover.setType(.tv)
        discover.query = ""
        await discover.search()
        #expect(discover.shownResults == nil)
        #expect(discover.trending.value?.map(\.name) == ["Show"])
    }

    @Test func searchFiltersByType() async {
        let fake = FakeSeerr()
        let show = SeerrTitle(id: SeerrTitleID(type: .tv, tmdbId: 5), name: "Dune Show")
        await fake.set(search: "dune", SeerrPage(page: 1, pages: 1, total: 2, results: [movie(1, "Dune"), show]))
        let discover = model(fake)
        discover.query = "dune"
        await discover.search()
        #expect(discover.shownResults?.count == 2)
        discover.type = .movie
        #expect(discover.shownResults?.map(\.name) == ["Dune"])
    }

    @Test func staleSearchNeverWins() async {
        let fake = FakeSeerr()
        await fake.set(search: "dun", SeerrPage(page: 1, pages: 1, total: 1, results: [movie(1, "Dun")]))
        await fake.set(search: "dune", SeerrPage(page: 1, pages: 1, total: 1, results: [movie(2, "Dune")]))
        await fake.set(holdSearches: true)
        let discover = model(fake)
        discover.query = "dun"
        let first = Task { await discover.search() }
        while await fake.heldCount < 1 { await Task.yield() }
        discover.query = "dune"
        let second = Task { await discover.search() }
        while await fake.heldCount < 2 { await Task.yield() }
        // The newer search answers first, then the older one.
        await fake.releaseNewest()
        await second.value
        #expect(discover.shownResults?.map(\.name) == ["Dune"])
        await fake.releaseHeld()
        await first.value
        #expect(discover.shownResults?.map(\.name) == ["Dune"])
    }

    @Test func blankQueryClearsResults() async {
        let fake = FakeSeerr()
        await fake.set(search: "dune", SeerrPage(page: 1, pages: 1, total: 1, results: [movie(1, "Dune")]))
        let discover = model(fake)
        discover.query = "dune"
        await discover.search()
        discover.query = "  "
        await discover.search()
        #expect(discover.shownResults == nil)
    }

    @Test func imageHintWhenCachingOff() async {
        let fake = FakeSeerr()
        await fake.set(cachesImages: false)
        let discover = model(fake)
        await discover.checkImages()
        #expect(discover.showsImageHint)
    }

    @Test func failedTrendingKeepsPrevious() async {
        let fake = FakeSeerr()
        await fake.set(trending: 1, SeerrPage(page: 1, pages: 1, total: 1, results: [movie(1, "One")]))
        let discover = model(fake)
        await discover.loadTrending()
        await fake.set(failure: .cancelled)
        await discover.loadTrending()
        guard case .loaded = discover.trending else {
            Issue.record("a cancelled load isn't a failure")
            return
        }
        #expect(discover.trending.value?.map(\.name) == ["One"])
    }
}

@MainActor
@Suite struct SeerrTitleModelTests {
    func show(seasons: [Int], available: [Int] = [], requested: [Int] = []) -> SeerrTitle {
        SeerrTitle(
            id: SeerrTitleID(type: .tv, tmdbId: 5), name: "Show",
            seasons: seasons.map { SeerrSeason(seasonNumber: $0) }, tvdbId: 50,
            mediaInfo: SeerrMediaInfo(
                id: 1, mediaType: .tv, tmdbId: 5, status: .partiallyAvailable,
                seasons: available.map { SeerrSeasonStatus(seasonNumber: $0, status: .available) },
                requests: requested.isEmpty ? [] : [SeerrRequest(id: 3, status: .approved, type: .tv, seasons: requested)]
            )
        )
    }

    func model(_ title: SeerrTitle, arr: [SeerrArrServer] = []) async -> SeerrTitleModel {
        let fake = FakeSeerr()
        await fake.set(titles: [title])
        await fake.set(arr: arr)
        let model = SeerrTitleModel(server: SeerrServer(tag: serverA, baseURL: baseA, client: fake), id: title.id)
        await model.load()
        return model
    }

    let radarr = SeerrArrServer(id: 0, name: "Main", isDefault: true, activeProfileId: 4, activeDirectory: "/tv", activeLanguageProfileId: 1)
    let radarr4K = SeerrArrServer(id: 1, name: "4K", is4k: true, isDefault: true, activeProfileId: 5, activeDirectory: "/tv4k")
    let other = SeerrArrServer(id: 2, name: "Other", activeProfileId: 7, activeDirectory: "/other")

    @Test func ratingsLoadWithTheTitleAndEmptyOnesAreDropped() async {
        let fake = FakeSeerr()
        let dune = movie(1, "Dune")
        await fake.set(titles: [dune])
        let model = SeerrTitleModel(server: SeerrServer(tag: serverA, baseURL: baseA, client: fake), id: dune.id)
        await model.load()
        #expect(model.ratings == nil)
        await fake.set(ratings: SeerrRatings(criticsScore: 90))
        await model.load()
        #expect(model.ratings?.criticsScore == 90)
    }

    @Test func requestableSkipsSpecialsAndRequested() async {
        let model = await model(show(seasons: [0, 1, 2, 3, 4], available: [1], requested: [2]))
        #expect(model.requestable() == [3, 4])
        #expect(model.canRequest())
        #expect(model.allSeasonsRequestedNote == nil)
    }

    @Test func allSeasonsRequestedDisablesRequest() async {
        let model = await model(show(seasons: [1, 2], available: [1], requested: [2]))
        #expect(!model.canRequest())
        #expect(model.allSeasonsRequestedNote == "All seasons requested")
    }

    @Test func fourKOnlyWithFourKServer() async {
        let plain = await model(show(seasons: [1]), arr: [radarr])
        #expect(!plain.canRequest(is4k: true))
        let fourK = await model(show(seasons: [1]), arr: [radarr, radarr4K])
        #expect(fourK.has4KServer)
        #expect(fourK.canRequest(is4k: true))
    }

    @Test func statusFromMediaInfo() {
        func info(_ status: SeerrMediaStatus) -> SeerrMediaInfo { SeerrMediaInfo(id: 1, mediaType: .movie, tmdbId: 1, status: status) }
        #expect(SeerrTitleStatus(nil) == .notRequested)
        #expect(SeerrTitleStatus(info(.available)) == .available)
        #expect(SeerrTitleStatus(info(.partiallyAvailable)) == .partlyAvailable)
        #expect(SeerrTitleStatus(info(.processing)) == .processing)
        #expect(SeerrTitleStatus(info(.pending)) == .pending)
        #expect(SeerrTitleStatus(info(.blocklisted)) == .blocklisted)
        #expect(SeerrTitleStatus(info(.unknown)) == .notRequested)
        #expect(SeerrTitleStatus(info(.available)).colorName == "green")
        #expect(SeerrTitleStatus(info(.pending)).colorName == "yellow")
    }

    @Test func draftStartsWithRequestableSeasonsTicked() async {
        let model = await model(show(seasons: [0, 1, 2, 3], available: [1]), arr: [radarr, other])
        let draft = model.makeDraft(is4k: false)
        #expect(draft.seasons == [2, 3])
        #expect(draft.server == radarr)
        #expect(draft.profileID == 4)
    }

    @Test func draftSendsOnlyChangedOverrides() async {
        let title = show(seasons: [1, 2])
        let model = await model(title, arr: [radarr, other])
        var draft = model.makeDraft(is4k: false)
        #expect(draft.request(for: title) == SeerrNewRequest(type: .tv, tmdbId: 5, tvdbId: 50, seasons: [1, 2]))
        draft.profileID = 9
        #expect(draft.request(for: title) == SeerrNewRequest(type: .tv, tmdbId: 5, tvdbId: 50, seasons: [1, 2], serverId: 0, profileId: 9, rootFolder: "/tv", languageProfileId: 1))
        draft.choose(other)
        #expect(draft.request(for: title).serverId == 2)
        #expect(draft.request(for: title).profileId == 7)
    }

    @Test func sendFailureKeepsDraftAndSaysWhy() async {
        let title = movie(9, "Dune")
        let fake = FakeSeerr()
        await fake.set(titles: [title])
        await fake.set(writeFailure: .server(status: 409, message: "Request for this media already exists."))
        let model = SeerrTitleModel(server: SeerrServer(tag: serverA, baseURL: baseA, client: fake), id: title.id)
        await model.load()
        let draft = model.makeDraft(is4k: false)
        #expect(await model.send(draft) == .failed("Request for this media already exists."))
        #expect(!model.sending)
    }

    @Test func sendRequestsMovie() async {
        let title = movie(9, "Dune")
        let fake = FakeSeerr()
        await fake.set(titles: [title])
        let model = SeerrTitleModel(server: SeerrServer(tag: serverA, baseURL: baseA, client: fake), id: title.id)
        await model.load()
        #expect(model.canRequest())
        #expect(await model.send(model.makeDraft(is4k: false)) == .done("Requested Dune"))
        #expect(await fake.sentRequests == [SeerrNewRequest(type: .movie, tmdbId: 9)])
    }
}

@Suite struct SeerrStatusAndMatchTests {
    @Test func updateFlagBecomesUpdateText() async throws {
        let info = try await SeerrStatus(client: FakeSeerr()).versionInfo()
        #expect(info == ServerVersionInfo(version: "3.5.2", update: "Update available"))
    }

    func radarr(_ url: String, fallback: String? = nil) -> ServiceInstance {
        ServiceInstance(kindID: "radarr", name: url, baseURL: URL(string: url)!, fallbackURL: fallback.flatMap(URL.init(string:)))
    }

    let address = SeerrArrAddress(id: 0, hostname: "Radarr.Local", port: 7878, baseUrl: "/radarr")

    @Test func matchesByHostPortAndBase() {
        let wanted = radarr("http://radarr.local:7878/radarr/")
        let found = SeerrArrMatch.instance(for: address, among: [radarr("http://radarr.local:7878/"), wanted])
        #expect(found?.id == wanted.id)
    }

    @Test func fallbackURLMatches() {
        let wanted = radarr("https://radarr.example.test", fallback: "http://radarr.local:7878/radarr")
        #expect(SeerrArrMatch.instance(for: address, among: [radarr("http://x.test"), wanted])?.id == wanted.id)
    }

    @Test func onlyServerWhenNoMatch() {
        let only = radarr("https://elsewhere.test")
        #expect(SeerrArrMatch.instance(for: address, among: [only])?.id == only.id)
        #expect(SeerrArrMatch.instance(for: nil, among: [only])?.id == only.id)
    }

    @Test func ambiguousGivesNil() {
        #expect(SeerrArrMatch.instance(for: address, among: [radarr("https://a.test"), radarr("https://b.test")]) == nil)
    }
}
