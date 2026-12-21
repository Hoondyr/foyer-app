import Core
import Foundation
import Testing
@testable import LibraryManagerCore

/// Final review findings for interactive search.
@Suite struct ReviewFindingTests {
    func pack(episodeNumbers: String, mapped: String = "[]") throws -> Release {
        let json = """
        {"guid":"g","indexerId":4,"title":"Show.S01.1080p","size":40000000000,"protocol":"torrent",
         "fullSeason":true,"episodeNumbers":\(episodeNumbers),"mappedEpisodeNumbers":\(mapped)}
        """
        return try JSONDecoder.server.decode(Release.self, from: Data(json.utf8))
    }

    @Test func fullSeasonPackWithoutEpisodeListUsesSeasonCount() throws {
        let release = try pack(episodeNumbers: "[]")
        let list = ReleaseList(releases: [release], runtimeMinutes: 60, seasonEpisodeCount: 10)
        let mbps = try #require(list.bitrateMbps(release))
        #expect(abs(mbps - 8.89) < 0.01)
    }

    @Test func mappedEpisodeNumbersCountAsEpisodes() throws {
        #expect(try pack(episodeNumbers: "[]", mapped: "[1,2,3,4]").episodeCount == 4)
    }

    @Test func idCombinesIndexerAndGuid() throws {
        let release = try pack(episodeNumbers: "[]")
        #expect(release.id == "4_g")
    }

    @Test func grabTrackerBlocksRepeatsWhileInFlightAndAfterSuccess() {
        var tracker = GrabTracker()
        let began1 = tracker.begin("a")
        #expect(began1)
        let began2 = tracker.begin("a")
        #expect(!began2)
        #expect(tracker.state("a") == .inFlight)
        tracker.finish("a", succeeded: true)
        #expect(tracker.state("a") == .sent)
        let began3 = tracker.begin("a")
        #expect(!began3)
    }

    @Test func grabTrackerAllowsRetryAfterFailure() {
        var tracker = GrabTracker()
        let began4 = tracker.begin("a")
        #expect(began4)
        tracker.finish("a", succeeded: false)
        #expect(tracker.state("a") == .idle)
        let began5 = tracker.begin("a")
        #expect(began5)
    }
}
