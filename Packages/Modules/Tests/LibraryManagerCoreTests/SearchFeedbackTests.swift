import Testing
@testable import LibraryManagerCore

@Suite struct SearchFeedbackTests {
    @Test func texts() {
        #expect(SearchFeedback.working(for: "Season 2") == "Searching Season 2…")
        #expect(SearchFeedback.result(nil, for: "Season 2") == .init(text: "Search started for Season 2", isFailure: false))
        #expect(SearchFeedback.result(.failed("No indexers"), for: "Season 2") == .init(text: "Search failed: No indexers", isFailure: true))
        #expect(SearchFeedback.result(.stillRunning, for: "Season 2") == .init(text: "Still searching Season 2 on the server", isFailure: false))
    }

    @Test func grabbedOneRelease() {
        let outcome = CommandOutcome.finished(message: "Episode search completed. 1 reports downloaded.")
        #expect(SearchFeedback.result(outcome, for: "S02E05") == .init(text: "Found and grabbed a release for S02E05", isFailure: false))
    }

    @Test func grabbedSeveralReleases() {
        let outcome = CommandOutcome.finished(message: "Completed search for 8 episodes. 3 reports downloaded.")
        #expect(SearchFeedback.result(outcome, for: "Season 2") == .init(text: "Found and grabbed 3 releases for Season 2", isFailure: false))
    }

    @Test func radarrMessageIsUnderstood() {
        let outcome = CommandOutcome.finished(message: "Movie search completed. 1 reports downloaded.")
        #expect(SearchFeedback.result(outcome, for: "Dune").text == "Found and grabbed a release for Dune")
    }

    @Test func nothingGrabbed() {
        let outcome = CommandOutcome.finished(message: "Completed search for 8 episodes. 0 reports downloaded.")
        // Nothing grabbed reads as a failure: the banner shows an X, as for other negative outcomes.
        #expect(SearchFeedback.result(outcome, for: "Season 2") == .init(text: "No suitable release found for Season 2", isFailure: true))
    }

    @Test func unknownMessageFallsBack() {
        #expect(SearchFeedback.result(.finished(message: nil), for: "Season 2").text == "Search finished for Season 2")
        #expect(SearchFeedback.result(.finished(message: "Done"), for: "Season 2").text == "Search finished for Season 2")
    }
}
