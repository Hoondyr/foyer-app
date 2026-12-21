import Core
import Foundation
import LibraryManagerCore
import Testing
@testable import LidarrCore

/// Missing albums from two servers merge newest release first; rows keep their server.
/// Also run in the Release build (see build.yml), where the merge once lost servers.
@MainActor @Suite struct AlbumMissingMultiServerTests {
    func date(_ text: String) -> Date { try! Date(text, strategy: .iso8601) }

    @Test func mergesByReleaseDate() async {
        let main = FakeLidarr()
        let other = FakeLidarr()
        await main.set(missing: [
            Album(id: 1, title: "New", artistId: 1, releaseDate: date("2025-01-01T00:00:00Z")),
            Album(id: 2, title: "Old", artistId: 1, releaseDate: date("2010-01-01T00:00:00Z")),
        ])
        await other.set(missing: [
            Album(id: 1, title: "Middle", artistId: 1, releaseDate: date("2018-01-01T00:00:00Z")),
            Album(id: 3, title: "Undated", artistId: 1),
        ])
        let list = LidarrMissing.list(servers: [ServerClient(tag: mainServer, client: main), ServerClient(tag: otherServer, client: other)])
        await list.reload()
        let rows = list.state.value ?? []
        #expect(rows.map(\.id) == [sid(1), sid(1, on: otherServer), sid(2), sid(3, on: otherServer)])
        #expect(rows.map(\.item.title) == ["New", "Middle", "Old", "Undated"])
    }

    @Test func unmonitorRemovesRow() async throws {
        let main = FakeLidarr()
        await main.set(missing: [Album(id: 1, title: "New", artistId: 1)])
        let list = LidarrMissing.list(servers: [ServerClient(tag: mainServer, client: main)])
        await list.reload()
        try await list.unmonitor(sid(1)) { () async throws(APIError) in try await main.setAlbumsMonitored(ids: [1], false) }
        #expect(list.state.value?.isEmpty == true)
        #expect(await main.calls.contains("monitor-albums/1/false"))
    }
}
