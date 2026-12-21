import Foundation
import Testing
@testable import SonarrCore

@Suite struct SeriesFilterTests {
    let date = { (iso: String) in try! Date(iso, strategy: .iso8601) }

    @Test func queryMatchesCaseAndDiacriticInsensitive() {
        let series = [Series(id: 1, title: "Pokémon"), Series(id: 2, title: "Bluey")]
        #expect(SeriesFilter.apply(series, query: "pokemon", filter: .all, sort: .title).map(\.id) == [1])
        #expect(SeriesFilter.apply(series, query: "  BLU ", filter: .all, sort: .title).map(\.id) == [2])
        #expect(SeriesFilter.apply(series, query: "", filter: .all, sort: .title).count == 2)
    }

    @Test func queryIgnoresLeadingArticleInSort() {
        let series = [
            Series(id: 1, title: "The Office", sortTitle: "office"),
            Series(id: 2, title: "Andor", sortTitle: "andor"),
            Series(id: 3, title: "Ted Lasso"),
        ]
        #expect(SeriesFilter.apply(series, query: "", filter: .all, sort: .title).map(\.id) == [2, 1, 3])
    }

    @Test func monitoredAndStatusFilters() {
        let series = [
            Series(id: 1, title: "A", status: .continuing, monitored: true),
            Series(id: 2, title: "B", status: .ended, monitored: false),
        ]
        #expect(SeriesFilter.apply(series, query: "", filter: .monitored, sort: .title).map(\.id) == [1])
        #expect(SeriesFilter.apply(series, query: "", filter: .unmonitored, sort: .title).map(\.id) == [2])
        #expect(SeriesFilter.apply(series, query: "", filter: .continuing, sort: .title).map(\.id) == [1])
        #expect(SeriesFilter.apply(series, query: "", filter: .ended, sort: .title).map(\.id) == [2])
    }

    @Test func missingEpisodesFilter() {
        let series = [
            Series(id: 1, title: "Complete", statistics: stats(files: 10, episodes: 10)),
            Series(id: 2, title: "Gaps", statistics: stats(files: 3, episodes: 10)),
            Series(id: 3, title: "No stats"),
        ]
        #expect(SeriesFilter.apply(series, query: "", filter: .missingEpisodes, sort: .title).map(\.id) == [2])
    }

    @Test func nextAiringSortPutsNilLast() {
        let series = [
            Series(id: 1, title: "None"),
            Series(id: 2, title: "Later", nextAiring: date("2027-02-01T00:00:00Z")),
            Series(id: 3, title: "Sooner", nextAiring: date("2027-01-01T00:00:00Z")),
        ]
        #expect(SeriesFilter.apply(series, query: "", filter: .all, sort: .nextAiring).map(\.id) == [3, 2, 1])
    }

    @Test func dateAddedAndSizeSortNewestAndLargestFirst() {
        let series = [
            Series(id: 1, title: "Old", statistics: stats(files: 1, episodes: 1, size: 5), added: date("2020-01-01T00:00:00Z")),
            Series(id: 2, title: "New", statistics: stats(files: 1, episodes: 1, size: 1), added: date("2025-01-01T00:00:00Z")),
        ]
        #expect(SeriesFilter.apply(series, query: "", filter: .all, sort: .dateAdded).map(\.id) == [2, 1])
        #expect(SeriesFilter.apply(series, query: "", filter: .all, sort: .sizeOnDisk).map(\.id) == [1, 2])
    }
}
