import Core
import Foundation
import Testing
@testable import TracearrCore

@MainActor
@Suite struct TracearrViewModelsTests {
    let base = URL(string: "https://h.test/tracearr/")!

    func server(_ name: String, _ fake: FakeTracearr) -> TracearrServer {
        TracearrServer(tag: ServerTag(id: UUID(), name: name), baseURL: base, client: fake)
    }

    @Test func nowPlayingMergesServers() async throws {
        let streams = try Samples.streams()
        let a = FakeTracearr(), b = FakeTracearr()
        a.streamsValue = [streams[0]]
        b.streamsValue = [streams[1], streams[2]]
        let model = NowPlayingModel(servers: [server("A", a), server("B", b)])
        #expect(!model.loaded)
        await model.load()
        #expect(model.loaded)
        // Newest start first.
        #expect(model.rows.map(\.stream.mediaTitle) == ["Paranoid Android", "Hello, Ms. Cobel", "Inception"])
        #expect(model.rows.first?.server.name == "B")
        #expect(model.rows.last?.posterURL?.absoluteString.hasPrefix("https://h.test/tracearr/api/v1/images/proxy") == true)
        #expect(model.failures.isEmpty)
    }

    @Test func nowPlayingKeepsLastOnFailure() async throws {
        let streams = try Samples.streams()
        let a = FakeTracearr()
        a.streamsValue = [streams[0]]
        let model = NowPlayingModel(servers: [server("A", a)])
        await model.load()
        a.failure = .timedOut
        await model.load()
        #expect(model.rows.count == 1)
        #expect(model.failures.map(\.server.name) == ["A"])
        a.failure = nil
        a.streamsValue = []
        await model.load()
        #expect(model.rows.isEmpty)
        #expect(model.failures.isEmpty)
    }

    @Test func todaySums() async {
        let a = FakeTracearr(), b = FakeTracearr()
        a.todayValue = TracearrToday(activeStreams: 1, todayPlays: 4, watchTimeHours: 2.5, alertsLast24h: 0, activeUsersToday: 2)
        b.todayValue = TracearrToday(activeStreams: 0, todayPlays: 1, watchTimeHours: 0.5, alertsLast24h: 1, activeUsersToday: 1)
        let model = TodayModel(servers: [server("A", a), server("B", b)])
        await model.load()
        #expect(model.today?.todayPlays == 5)
        #expect(model.today?.watchTimeHours == 3)
        #expect(model.today?.alertsLast24h == 1)
    }

    @Test func todayWithOneServerFailing() async {
        let a = FakeTracearr(), b = FakeTracearr()
        a.todayValue = TracearrToday(activeStreams: 1, todayPlays: 4, watchTimeHours: 2.5, alertsLast24h: 0, activeUsersToday: 2)
        b.failure = .unauthorized
        let model = TodayModel(servers: [server("A", a), server("B", b)])
        await model.load()
        #expect(model.today?.todayPlays == 4)
        #expect(model.failures.map(\.server.name) == ["B"])
    }

    @Test func stopRemovesStream() async throws {
        let fake = FakeTracearr()
        fake.streamsValue = try Samples.streams()
        let model = StreamsModel(server: server("A", fake))
        await model.load()
        let row = try #require(model.rows.first { $0.stream.mediaTitle == "Inception" })
        let result = await model.stop(row, message: "Bedtime")
        #expect(result == .stopped)
        #expect(!model.rows.contains { $0.id == row.id })
        #expect(fake.requests.contains("stop \(row.stream.id) Bedtime"))
    }

    @Test func stopAlreadyEndedRemovesStream() async throws {
        let fake = FakeTracearr()
        fake.streamsValue = try Samples.streams()
        let model = StreamsModel(server: server("A", fake))
        await model.load()
        let row = try #require(model.rows.first)
        fake.stopFailure = .notFound
        #expect(await model.stop(row, message: nil) == .alreadyEnded)
        #expect(!model.rows.contains { $0.id == row.id })
        fake.stopFailure = .server(status: 500, message: "boom")
        let other = try #require(model.rows.first)
        #expect(await model.stop(other, message: nil) == .failed(.server(status: 500, message: "boom")))
        #expect(model.rows.contains { $0.id == other.id })
    }

    @Test func downServerWarnings() async throws {
        let fake = FakeTracearr()
        fake.serversValue = TracearrServers(servers: [
            TracearrMediaServer(id: "1", name: "Jellyfin", status: .down),
            TracearrMediaServer(id: "2", name: "Attic", status: .down, reason: "unauthorized"),
            TracearrMediaServer(id: "3", name: "Old", status: .down, historical: true),
            TracearrMediaServer(id: "4", name: "Plex", status: .up),
        ], tracearrVersion: "3.3.3")
        let model = StreamsModel(server: server("A", fake))
        await model.load()
        #expect(model.warnings == ["Jellyfin is down", "Attic rejected Tracearr's sign-in"])
        #expect(model.showsServerNames)
    }

    @Test func streamsLoadFailureKeepsRows() async throws {
        let fake = FakeTracearr()
        fake.streamsValue = try Samples.streams()
        let model = StreamsModel(server: server("A", fake))
        await model.load()
        fake.failure = .timedOut
        await model.load()
        #expect(model.rows.count == 3)
        if case .failed(.timedOut, _) = model.state {} else { Issue.record("expected a failed state") }
    }

    @Test func pagingAppendsAndStops() async throws {
        let plays = try Samples.plays()
        let fake = FakeTracearr()
        fake.pages = ["": TracearrPage(items: [plays[0]], nextCursor: "c2"), "c2": TracearrPage(items: [plays[1]], nextCursor: nil)]
        let model = HistoryModel(server: server("A", fake))
        await model.loadFirst()
        #expect(model.items.map(\.id) == [plays[0].id])
        #expect(model.hasMore)
        await model.loadMore()
        #expect(model.items.map(\.id) == [plays[0].id, plays[1].id])
        #expect(!model.hasMore)
        await model.loadMore()
        #expect(fake.requests.filter { $0.hasPrefix("history") }.count == 2)
    }

    @Test func reloadShowsNewPlays() async throws {
        let plays = try Samples.plays()
        let fake = FakeTracearr()
        fake.pages = ["": TracearrPage(items: [plays[0]], nextCursor: "c2"), "c2": TracearrPage(items: [plays[1]], nextCursor: nil)]
        let model = HistoryModel(server: server("A", fake))
        await model.loadFirst()
        await model.loadMore()
        // A new play arrives: a reload starts again from the first page.
        fake.pages[""] = TracearrPage(items: [plays[1], plays[0]], nextCursor: nil)
        await model.loadFirst()
        #expect(model.items.map(\.id) == [plays[1].id, plays[0].id])
        #expect(!model.hasMore)
    }

    @Test func historyStartsWithWhatsPlaying() async throws {
        let plays = try Samples.plays()
        let streams = try Samples.streams()
        let fake = FakeTracearr()
        fake.streamsValue = [streams[0], streams[2]]
        fake.pages = ["": TracearrPage(items: [plays[0]], nextCursor: "c2"), "c2": TracearrPage(items: [plays[1]], nextCursor: nil)]
        let model = HistoryModel(server: server("A", fake))
        await model.loadFirst()
        // Tracearr's history leaves out plays still going, so the live ones lead, newest first.
        #expect(model.items.map(\.id) == [streams[2].id, streams[0].id, plays[0].id])
        #expect(model.items[0].isActive)
        await model.loadMore()
        #expect(model.items.count == 4)
        // A user's history has no live rows: streams carry no user id.
        await model.setUser("u1")
        #expect(model.items.map(\.id) == [plays[0].id])
    }

    @Test func livePlayReplacesItsHistoryRow() throws {
        let plays = try Samples.plays()
        // plays[1] is still going (no stop time); a live stream of the same title by the same user replaces it.
        let live = plays[1].stream
        let merged = TracearrPlay.mergingLive([live], into: plays)
        #expect(merged.count == 2)
        #expect(merged[0].id == live.id)
        #expect(merged[0].watchedMS == 0)
    }

    @Test func pageErrorKeepsItems() async throws {
        let plays = try Samples.plays()
        let fake = FakeTracearr()
        fake.pages = ["": TracearrPage(items: [plays[0]], nextCursor: "c2")]
        let model = HistoryModel(server: server("A", fake))
        await model.loadFirst()
        fake.pageFailure = .timedOut
        await model.loadMore()
        #expect(model.items.count == 1)
        #expect(model.pageError == .timedOut)
        #expect(model.hasMore)
    }

    @Test func userFilterReloads() async throws {
        let plays = try Samples.plays()
        let fake = FakeTracearr()
        fake.pages = ["": TracearrPage(items: plays, nextCursor: nil)]
        let model = HistoryModel(server: server("A", fake))
        await model.loadFirst()
        await model.setUser("u1")
        #expect(model.userID == "u1")
        #expect(fake.requests.last == "history  u1")
    }
}
