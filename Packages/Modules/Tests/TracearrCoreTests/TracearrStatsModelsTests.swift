import Core
import Foundation
import Testing
import TestSupport
@testable import TracearrCore

@Suite struct TracearrStatsModelsTests {
    func decode<T: Decodable>(_ type: T.Type, _ name: String) throws -> T {
        try JSONDecoder.server.decode(type, from: fixture(name, in: .module))
    }

    @Test func decodesActivity() throws {
        let activity = try decode(TracearrActivity.self, "activity")
        #expect(activity.quality.directPlay == 10)
        #expect(activity.quality.transcodePercent == 13)
        #expect(activity.quality.total == 16)
        #expect(activity.plays.map(\.count) == [4, 7, 0])
        #expect(activity.byHour.map(\.hour) == [0, 21])
        #expect(activity.byWeekday.map(\.name) == ["Sun", "Mon"])
        #expect(activity.platforms.map(\.name) == ["Android TV", "Unknown"])
        #expect(activity.hasPlays)
    }

    @Test func playBucketsReadAsLocalTimes() throws {
        let activity = try decode(TracearrActivity.self, "activity")
        let zone = try #require(TimeZone(identifier: "Europe/Amsterdam"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let day = try #require(activity.plays[0].date(in: zone))
        #expect(calendar.dateComponents([.year, .month, .day, .hour], from: day) == DateComponents(year: 2026, month: 12, day: 18, hour: 0))
        let bucket = try #require(activity.plays[2].date(in: zone))
        #expect(calendar.component(.day, from: bucket) == 20)
    }

    @Test func decodesLibrariesAndNamesThem() throws {
        let libraries = try decode(TracearrLibraries.self, "libraries").libraries
        #expect(libraries.count == 4)
        #expect(libraries[0].totalBytes == 4_398_046_511_104)
        #expect(libraries[0].kind == .movies)
        #expect(libraries[1].kind == .shows)
        #expect(libraries[3].kind == .other)
        // Highest count first.
        #expect(libraries[0].resolutions.map(\.name) == ["1080p", "4k", "720p"])
        #expect(TracearrLibrary.titles(libraries) == ["Movies", "TV Shows", "Movies 2", "Library"])
    }

    @Test func decodesTopMedia() throws {
        let page = try decode(TracearrPage<TracearrTopMedia>.self, "top-media")
        #expect(page.items.map(\.title) == ["Inception", "Arrival"])
        #expect(page.items[0].plays == 5)
        #expect(page.items[0].watchTimeMS == 31_000_000)
        #expect(page.items[0].viewers == 3)
        #expect(page.items[1].year == nil)
    }

    @Test func decodesUserStats() throws {
        let stats = try decode(TracearrUserStats.self, "user-stats")
        #expect(stats.allTime.plays == 420)
        #expect(stats.allTime.watchTimeMS == 1_512_000_000)
        #expect(stats.last30.plays == 30)
        #expect(stats.last7.plays == 0)
        #expect(stats.topGenres.map(\.plays) == [120, 80])
    }

    @Test func periodDays() {
        #expect(TracearrPeriod.allCases.map(\.days) == [7, 30, 365])
        #expect(TracearrPeriod.month.rawValue == "month")
    }

    @Test func streamUsernameFindsThePerson() {
        let users = [TracearrUser(id: "1", name: "Alice Smith", username: "alice"), TracearrUser(id: "2", name: "bob")]
        #expect(TracearrUser.match("Alice", in: users)?.id == "1")
        #expect(TracearrUser.match("BOB", in: users)?.id == "2")
        #expect(TracearrUser.match("carol", in: users) == nil)
    }

    @Test func mediaPosterUsesALibraryItStillIsIn() throws {
        let media = try decode(TracearrMedia.self, "media")
        let base = try #require(URL(string: "https://h.test/tracearr/"))
        let url = try #require(media.posterURL(base: base))
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(url.path == "/tracearr/api/v1/images/proxy")
        #expect(items.first { $0.name == "server" }?.value == "7a1c0a4e-0000-4000-8000-000000000001")
        #expect(items.first { $0.name == "url" }?.value == "/Items/a1b2c3/Images/Primary")
        #expect(items.first { $0.name == "fallback" }?.value == "poster")
    }

    @Test func plexPosterPath() {
        #expect(TracearrMedia.posterPath(serverType: "plex", ratingKey: "27") == "/library/metadata/27/thumb")
        #expect(TracearrMedia.posterPath(serverType: "emby", ratingKey: "x") == "/Items/x/Images/Primary")
        #expect(TracearrMedia.posterPath(serverType: "tofa", ratingKey: "x") == nil)
    }

    @Test func customLibraryNamesWin() throws {
        let libraries = try decode(TracearrLibraries.self, "libraries").libraries
        #expect(TracearrLibrary.titles(libraries, names: [libraries[2].id: "Anime", libraries[0].id: "  "]) == ["Movies", "TV Shows", "Anime", "Library"])
    }
}
