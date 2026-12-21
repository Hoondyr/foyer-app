import Core
import Testing
@testable import LibraryManagerCore

@Suite struct DownloadStateTests {
    let queued = DownloadState(status: .queued, progress: 0, timeLeft: nil, sizeBytes: 10)
    let downloading = DownloadState(status: .downloading, progress: 0.5, timeLeft: .seconds(9), sizeBytes: 10)

    @Test func mapsARecord() {
        let state = downloadState(status: "downloading", trackedDownloadState: "downloading", size: 100, sizeleft: 25, timeleft: "00:00:52")
        #expect(state.status == .downloading)
        #expect(state.progress == 0.75)
        #expect(state.timeLeft == .seconds(52))
        #expect(state.sizeBytes == 100)
    }

    @Test func activeDownloadWinsEitherWay() {
        #expect(DownloadState.preferred(queued, downloading) == downloading)
        #expect(DownloadState.preferred(downloading, queued) == downloading)
        #expect(DownloadState.preferred(nil, queued) == queued)
    }

    @Test func foldsByIDAndSkipsUnmatched() {
        let records: [(Int?, DownloadState)] = [(1, queued), (1, downloading), (2, queued), (nil, downloading)]
        let map = DownloadState.byID(records, id: \.0, state: \.1)
        #expect(map == [1: downloading, 2: queued])
    }
}
