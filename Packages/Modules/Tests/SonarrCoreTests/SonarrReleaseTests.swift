import Core
import Foundation
import LibraryManagerCore
import TestSupport
import Testing
@testable import SonarrCore

@Suite struct SonarrReleaseTests {
    let host = uniqueHost()
    var client: SonarrClient {
        SonarrClient(http: HTTPClient(session: StubURLProtocol.session()),
                     connection: Connection(baseURL: URL(string: "https://\(host)/")!, apiKey: "k"))
    }

    func lastQuery() -> Set<String> {
        Set((StubURLProtocol.requests(for: host).last?.url?.query ?? "").split(separator: "&").map(String.init))
    }

    @Test func episodeReleasesQuery() async throws {
        StubURLProtocol.route(host: host, ["GET /api/v3/release": .json(Data("[]".utf8))])
        _ = try await client.releases(episodeID: 10)
        #expect(lastQuery() == ["episodeId=10"])
    }

    @Test func seasonReleasesQuery() async throws {
        StubURLProtocol.route(host: host, ["GET /api/v3/release": .json(Data("[]".utf8))])
        _ = try await client.releases(seriesID: 1, season: 2)
        #expect(lastQuery() == ["seriesId=1", "seasonNumber=2"])
    }

    @Test func searchReturnsCommandID() async throws {
        StubURLProtocol.route(host: host, ["POST /api/v3/command": .json(Data(#"{"id":77,"name":"SeriesSearch"}"#.utf8), status: 201)])
        #expect(try await client.searchSeries(id: 1) == 77)
        #expect(try await client.searchSeason(seriesID: 1, season: 2) == 77)
        #expect(try await client.searchEpisodes(ids: [3]) == 77)
    }

    @Test func commandStatusPath() async throws {
        StubURLProtocol.route(host: host, ["GET /api/v3/command/77": .json(Data(#"{"id":77,"status":"started"}"#.utf8))])
        #expect(try await client.commandStatus(id: 77).state == .started)
    }

    @Test func episodeSearchTitle() {
        let series = Series(id: 1, title: "Show")
        let episode = Episode(id: 10, seriesId: 1, seasonNumber: 2, episodeNumber: 5, title: "Pilot")
        let search = EpisodeReleaseSearch(client: client, series: series, episode: episode)
        #expect(search.title == "S02E05 · Pilot")
        #expect(SeasonReleaseSearch(client: client, series: series, season: 2).title == "Season 2")
        #expect(SeasonReleaseSearch(client: client, series: series, season: 0).title == "Specials")
    }

    @Test func decodesSeriesRuntime() throws {
        let series = try JSONDecoder.server.decode(Series.self, from: Data(#"{"id":1,"title":"S","runtime":45}"#.utf8))
        #expect(series.runtime == 45)
    }
}
