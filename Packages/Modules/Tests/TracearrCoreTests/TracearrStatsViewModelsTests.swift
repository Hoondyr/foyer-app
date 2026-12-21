import Core
import Foundation
import Testing
import TestSupport
@testable import TracearrCore

@MainActor
@Suite struct TracearrStatsViewModelsTests {
    let base = URL(string: "https://h.test/tracearr/")!

    func server(_ fake: FakeTracearr) -> TracearrServer {
        TracearrServer(tag: ServerTag(id: UUID(), name: "A"), baseURL: base, client: fake)
    }

    func decode<T: Decodable>(_ type: T.Type, _ name: String) throws -> T {
        try JSONDecoder.server.decode(type, from: fixture(name, in: .module))
    }

    func filled() throws -> FakeTracearr {
        let fake = FakeTracearr()
        fake.activityValue = try decode(TracearrActivity.self, "activity")
        fake.librariesValue = try decode(TracearrLibraries.self, "libraries").libraries
        let top = try decode(TracearrPage<TracearrTopMedia>.self, "top-media").items
        fake.topValue = ["movie": top, "show": [top[1]]]
        fake.userStatsValue = try decode(TracearrUserStats.self, "user-stats")
        return fake
    }

    @Test func loadsEverySection() async throws {
        let fake = try filled()
        let model = StatsModel(server: server(fake))
        await model.load()
        #expect(model.activity.value?.quality.total == 16)
        #expect(model.libraries.value?.count == 4)
        #expect(model.topMovies.value?.map(\.title) == ["Inception", "Arrival"])
        #expect(model.topShows.value?.map(\.title) == ["Arrival"])
        #expect(Set(fake.requests).isSuperset(of: ["activity month", "libraries", "top movie 30", "top show 30", "users"]))
    }

    @Test func oneSectionFailingLeavesTheRest() async throws {
        let fake = try filled()
        fake.failing = ["libraries"]
        let model = StatsModel(server: server(fake))
        await model.load()
        #expect(model.libraries.failure == .notFound)
        #expect(model.activity.value != nil)
        #expect(model.topMovies.value?.count == 2)
    }

    @Test func periodChangeReloadsActivityAndTopOnly() async throws {
        let fake = try filled()
        let model = StatsModel(server: server(fake))
        await model.load()
        let before = fake.requests.count
        await model.setPeriod(.week)
        #expect(model.period == .week)
        #expect(Set(fake.requests.dropFirst(before).filter { !$0.hasPrefix("media ") }) == ["activity week", "top movie 7", "top show 7"])
    }

    @Test func personLoadsStatsAndTheirPlays() async throws {
        let fake = try filled()
        let model = PersonModel(server: server(fake), userID: "u1", name: "Alice")
        await model.load()
        #expect(model.stats.value?.last30.plays == 30)
        #expect(model.history.userID == "u1")
        #expect(fake.requests.contains("userStats u1"))
        #expect(fake.requests.contains("history  u1"))
    }

    @Test func mostWatchedGetsPostersAndPeopleLoad() async throws {
        let fake = try filled()
        fake.mediaValue = try decode(TracearrMedia.self, "media")
        fake.usersValue = [TracearrUser(id: "u1", name: "Alice", username: "alice")]
        let model = StatsModel(server: server(fake))
        await model.load()
        let first = try #require(model.topMovies.value?.first)
        #expect(model.posters[first.id]?.absoluteString.contains("images/proxy") == true)
        #expect(model.people.value?.map(\.name) == ["Alice"])
    }
}
