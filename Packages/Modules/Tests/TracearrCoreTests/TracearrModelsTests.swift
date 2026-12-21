import Core
import Foundation
import Testing
import TestSupport
@testable import TracearrCore

@Suite struct TracearrModelsTests {
    func decode<T: Decodable>(_ type: T.Type, _ name: String) throws -> T {
        try JSONDecoder.server.decode(T.self, from: fixture(name, in: .module))
    }

    @Test func decodesServers() throws {
        let servers = try decode(TracearrServers.self, "servers")
        #expect(servers.tracearrVersion == "3.3.3")
        #expect(servers.servers.map(\.name) == ["Jellyfin", "Attic", "Old"])
        #expect(servers.servers[0].status == .up)
        #expect(servers.servers[0].activeStreams == 2)
        #expect(servers.servers[0].version == "10.11.2")
        #expect(servers.servers[1].status == .down)
        #expect(servers.servers[1].reason == "unauthorized")
        #expect(servers.servers[2].historical)
    }

    @Test func unknownStatusIsUnknown() throws {
        let servers = try decode(TracearrServers.self, "servers")
        #expect(servers.servers[2].status == .unknown)
    }

    @Test func decodesStreams() throws {
        let streams = try decode(TracearrStreams.self, "streams")
        #expect(streams.streams.count == 3)
        let movie = streams.streams[0]
        #expect(movie.title == "Inception")
        #expect(movie.subtitle == "2010")
        #expect(movie.username == "alice")
        #expect(movie.decision == .directPlay)
        #expect(movie.resolution == "4K")
        #expect(movie.player == "Infuse")
        #expect(movie.progress == 1_260_000.0 / 8_880_000.0)
        #expect(!movie.isPaused)
        #expect(movie.transcodeReasons.isEmpty)
        #expect(streams.summary.total == 3)
        #expect(streams.summary.totalBitrate == "45.2 Mbps")
        #expect(streams.summary.directPlays == 1)
    }

    @Test func startTimes() throws {
        let streams = try decode(TracearrStreams.self, "streams").streams
        #expect(streams[0].startedAt == Date(timeIntervalSince1970: 1_791_279_540))
        #expect(streams[1].startedAt == Date(timeIntervalSince1970: 1_791_280_805))
        #expect(abs(streams[2].startedAt.timeIntervalSince1970 - 1_791_280_860.123) < 0.01)
    }

    @Test func episodeTitles() throws {
        let episode = try decode(TracearrStreams.self, "streams").streams[1]
        #expect(episode.title == "Severance")
        #expect(episode.subtitle == "S2E3 · Hello, Ms. Cobel")
        #expect(episode.isPaused)
        #expect(episode.decision == .transcode)
        #expect(episode.transcodeReasons == ["VideoCodecNotSupported", "ContainerBitrateExceedsLimit"])
        #expect(episode.subtitleTrack == "ENG · PGS · Burned In")
    }

    @Test func decodesNullableStream() throws {
        let streams = try decode(TracearrStreams.self, "streams").streams
        #expect(streams[1].progress == nil)
        #expect(streams[1].posterPath == nil)
        let track = streams[2]
        #expect(track.title == "Paranoid Android")
        #expect(track.subtitle == "Radiohead · OK Computer")
        #expect(track.decision == .directStream)
        #expect(track.progress == 1)
    }

    @Test func decodesHistoryPage() throws {
        let page = try decode(TracearrPage<TracearrPlay>.self, "history")
        #expect(page.nextCursor == "eyJ0IjoiMjAyNi0xMC0wNSJ9")
        #expect(page.items.count == 2)
        let play = page.items[0]
        #expect(play.stream.title == "Inception")
        #expect(play.watched)
        #expect(play.percentComplete == 95.8)
        #expect(play.watchedMS == 8_500_000)
        #expect(play.stoppedAt != nil)
        #expect(play.userID == "9b2d4f6e-8a0c-4e1f-b3d5-7a9c1e3f5b70")
        #expect(play.stream.username == "alice")
        #expect(page.items[1].stream.username == "Unknown")
        #expect(page.items[1].percentComplete == nil)
    }

    /// Tracearr's history sends `progress_ms` and `total_duration_ms` as strings (Postgres bigints
    /// that its query passes through raw).
    @Test func decodesHistoryWithNumbersAsStrings() throws {
        let page = try decode(TracearrPage<TracearrPlay>.self, "history-real")
        #expect(page.items.count == 2)
        #expect(page.items[0].stream.progressMS == 8_500_000)
        #expect(page.items[0].stream.durationMS == 8_880_000)
        #expect(page.items[1].stream.progressMS == 600_000)
        #expect(page.items[1].stream.durationMS == nil)
    }

    @Test func playStillGoingIsActive() throws {
        let page = try decode(TracearrPage<TracearrPlay>.self, "history-real")
        #expect(!page.items[0].isActive)
        #expect(page.items[1].isActive)
    }

    @Test func decodesViolations() throws {
        let page = try decode(TracearrPage<TracearrViolation>.self, "violations")
        #expect(page.nextCursor == nil)
        let first = page.items[0]
        #expect(first.severity == .high)
        #expect(first.ruleName == "Too many streams")
        #expect(first.username == "Alice")
        #expect(first.serverName == "Jellyfin")
        #expect(first.mediaTitle == "Inception")
        #expect(first.ipAddress == "203.0.113.9")
        #expect(first.acknowledgedAt == nil)
        #expect(first.actions.isEmpty)
        #expect(page.items[1].severity == .low)
        #expect(page.items[1].acknowledgedAt != nil)
        #expect(page.items[1].mediaTitle == nil)
    }

    @Test func decodesViolationDetail() throws {
        let violation = try decode(TracearrViolation.self, "violation")
        #expect(violation.severity == .warning)
        #expect(violation.actions.count == 2)
        #expect(violation.actions[0].title == "Kill Stream")
        #expect(violation.actions[0].success)
        #expect(violation.actions[1].skipped)
        #expect(violation.actions[1].skipReason == "No destination")
    }

    @Test func decodesUsers() throws {
        let page = try decode(TracearrPage<TracearrUser>.self, "users")
        #expect(page.items.map(\.name) == ["Alice", "bob"])
    }

    @Test func decodesToday() throws {
        let today = try decode(TracearrToday.self, "today")
        #expect(today.activeStreams == 2)
        #expect(today.todayPlays == 14)
        #expect(today.watchTimeHours == 6.5)
        #expect(today.alertsLast24h == 1)
        #expect(today.activeUsersToday == 3)
    }

    @Test func todayAdds() throws {
        let today = try decode(TracearrToday.self, "today")
        let sum = today + today
        #expect(sum.todayPlays == 28)
        #expect(sum.watchTimeHours == 13)
        #expect(sum.alertsLast24h == 2)
    }

    @Test func posterURLKeepsBasePath() throws {
        let base = try #require(URL(string: "https://h.test/tracearr/"))
        let url = TracearrPoster.url(path: "/api/v1/images/proxy?server=x&url=%2Fa", base: base)
        #expect(url?.absoluteString == "https://h.test/tracearr/api/v1/images/proxy?server=x&url=%2Fa")
        let plain = try #require(URL(string: "https://h.test"))
        #expect(TracearrPoster.url(path: "/api/v1/images/proxy?server=x", base: plain)?.absoluteString == "https://h.test/api/v1/images/proxy?server=x")
        #expect(TracearrPoster.url(path: "https://img.example.com/ok.jpg", base: base)?.absoluteString == "https://img.example.com/ok.jpg")
        #expect(TracearrPoster.url(path: nil, base: base) == nil)
    }
}
