import Testing
@testable import SonarrCore

/// Sonarr's own series progress bar colours.
@Suite struct SeriesProgressKindTests {
    @Test func completeEndedIsGreen() {
        #expect(SeriesProgressKind(files: 10, total: 10, status: .ended, monitored: true) == .completeEnded)
    }

    @Test func completeContinuingIsBlue() {
        #expect(SeriesProgressKind(files: 10, total: 10, status: .continuing, monitored: true) == .completeContinuing)
    }

    @Test func missingMonitoredIsRed() {
        #expect(SeriesProgressKind(files: 3, total: 10, status: .continuing, monitored: true) == .missing)
    }

    @Test func missingUnmonitoredIsOrange() {
        #expect(SeriesProgressKind(files: 3, total: 10, status: .ended, monitored: false) == .unmonitored)
    }
}
