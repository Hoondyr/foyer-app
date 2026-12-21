import Testing
@testable import Core

@Suite struct FilterEmptyTextTests {
    @Test func namesTheFilter() {
        #expect(FilterEmptyText.title == "No Matches")
        #expect(FilterEmptyText.description(items: "series", filter: "Unmonitored") == "No series match the Unmonitored filter.")
        #expect(FilterEmptyText.description(items: "history events", filter: "Failed") == "No history events match the Failed filter.")
    }
}
