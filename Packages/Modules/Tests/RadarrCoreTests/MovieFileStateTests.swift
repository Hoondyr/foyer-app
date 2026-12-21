import Testing
@testable import RadarrCore

@Suite struct MovieFileStateTests {
    @Test func withFileIsDownloaded() {
        let state = MovieFileState(Movie(id: 1, title: "A", hasFile: true, isAvailable: true))
        #expect(state == .downloaded)
        #expect(state.cardText == "Downloaded")
    }

    @Test func availableMonitoredWithoutFileIsMissing() {
        let state = MovieFileState(Movie(id: 1, title: "A", monitored: true, hasFile: false, isAvailable: true))
        #expect(state == .missing)
        #expect(state.cardText == "Missing")
    }

    @Test func availableUnmonitoredWithoutFileIsNotDownloaded() {
        let state = MovieFileState(Movie(id: 1, title: "A", monitored: false, hasFile: false, isAvailable: true))
        #expect(state == .notDownloaded)
        #expect(state.cardText == "Not downloaded")
    }

    @Test func notAvailableIsNotReleased() {
        #expect(MovieFileState(Movie(id: 1, title: "A", hasFile: false, isAvailable: false)) == .notReleased)
        #expect(MovieFileState(Movie(id: 1, title: "A", hasFile: false, isAvailable: nil)).cardText == "Not released")
    }
}
