import Core
import Foundation
import Testing
@testable import SonarrCore

/// Queue records as the server sends them: `(episodeId, status)`, with `nil` for an unmatched download.
func sonarrQueue(_ entries: [(Int?, String)]) throws -> [SonarrQueueRecord] {
    let items = entries.enumerated().map { index, entry in
        let episode = entry.0.map { #", "episodeId": \#($0)"# } ?? ""
        return #"{"id": \#(index + 1), "status": "\#(entry.1)", "size": 100, "sizeleft": 50, "statusMessages": []\#(episode)}"#
    }
    return try JSONDecoder().decode([SonarrQueueRecord].self, from: Data("[\(items.joined(separator: ","))]".utf8))
}

@MainActor
@Suite struct SeriesDownloadsTests {
    let fake = FakeSonarr()

    func loadedModel() async -> SeriesDetailModel {
        await fake.set(series: [Series(id: 1, title: "Show", seasons: [Season(seasonNumber: 1, monitored: true)])])
        await fake.set(episodes: (1...4).map {
            Episode(id: 10 + $0, seriesId: 1, seasonNumber: 1, episodeNumber: $0, hasFile: false, monitored: true, episodeFileId: nil)
        })
        let model = SeriesDetailModel(seriesID: 1, client: fake)
        await model.load()
        return model
    }

    /// A season pack arrives as one record per episode; each episode gets its state.
    @Test func seasonPackMarksEveryEpisode() async throws {
        let model = await loadedModel()
        await fake.set(queueDetails: try sonarrQueue([(12, "downloading"), (13, "downloading"), (14, "queued"), (nil, "downloading")]))
        await model.refreshDownloads()
        #expect(Set(model.downloads.keys) == [12, 13, 14])
        #expect(model.downloads[12]?.status == .downloading)
        #expect(model.downloads[12]?.progress == 0.5)
        let summary = model.downloadSummary(season: 1)
        #expect(summary.downloading == 2)
        #expect(summary.queued == 1)
    }

    @Test func failedPollKeepsStatesQuietly() async throws {
        let model = await loadedModel()
        await fake.set(queueDetails: try sonarrQueue([(12, "downloading")]))
        await model.refreshDownloads()
        await fake.set(queueDetailsFailure: .unreachable("x"))
        await model.refreshDownloads()
        #expect(model.downloads[12]?.status == .downloading)
        #expect(model.lastActionError == nil)
    }

    @Test func finishedDownloadReloadsOnce() async throws {
        let model = await loadedModel()
        await fake.set(queueDetails: try sonarrQueue([(12, "downloading")]))
        await model.refreshDownloads()
        await model.refreshDownloads()
        #expect(await fake.calls.filter { $0 == "series/1" }.count == 1)
        await fake.set(queueDetails: [])
        await model.refreshDownloads()
        await model.refreshDownloads()
        #expect(await fake.calls.filter { $0 == "series/1" }.count == 2)
        #expect(model.downloads.isEmpty)
    }

    /// A reload that fails leaves the old state, so the next poll tries the reload again.
    @Test func failedReloadIsRetried() async throws {
        let model = await loadedModel()
        await fake.set(queueDetails: try sonarrQueue([(12, "downloading")]))
        await model.refreshDownloads()
        await fake.set(queueDetails: [])
        await fake.set(failure: .unreachable("x"))
        await model.refreshDownloads()
        #expect(model.downloads[12] != nil)
        await fake.set(failure: nil)
        await model.refreshDownloads()
        #expect(model.downloads.isEmpty)
        #expect(await fake.calls.filter { $0 == "series/1" }.count == 3)
    }

    /// Pull to refresh: the server checks its download clients, the command is awaited, then the queue is read.
    @Test func pullToRefreshAsksTheDownloadClientFirst() async throws {
        let model = await loadedModel()
        await fake.set(refreshCommandID: 5)
        await model.refreshFromDownloadClient()
        let calls = await fake.calls
        let start = try #require(calls.firstIndex(of: "refresh-downloads"))
        #expect(Array(calls[start...]) == ["refresh-downloads", "command/5", "queue-details"])
    }
}
