import Foundation
import Testing
@testable import RadarrCore

@Suite struct MovieFilterTests {
    let now = try! Date("2026-12-08T12:00:00Z", strategy: .iso8601)
    func date(_ iso: String) -> Date { try! Date(iso, strategy: .iso8601) }

    @Test func missingMeansMonitoredAvailableWithoutFile() {
        let movies = [
            Movie(id: 1, title: "Missing", monitored: true, hasFile: false, isAvailable: true),
            Movie(id: 2, title: "Have", monitored: true, hasFile: true, isAvailable: true),
            Movie(id: 3, title: "Unmonitored", monitored: false, hasFile: false, isAvailable: true),
            Movie(id: 4, title: "Not out", monitored: true, hasFile: false, isAvailable: false),
        ]
        #expect(MovieFilter.apply(movies, query: "", filter: .missing, sort: .title, now: now).map(\.id) == [1])
        #expect(MovieFilter.apply(movies, query: "", filter: .downloaded, sort: .title, now: now).map(\.id) == [2])
    }

    @Test func unreleasedUsesEarliestFutureRelease() {
        let movies = [
            Movie(id: 1, title: "Future", inCinemas: date("2027-03-01T00:00:00Z"), digitalRelease: date("2027-05-01T00:00:00Z")),
            Movie(id: 2, title: "Out", inCinemas: date("2026-01-01T00:00:00Z")),
            Movie(id: 3, title: "No dates", status: .announced),
        ]
        #expect(MovieFilter.apply(movies, query: "", filter: .unreleased, sort: .title, now: now).map(\.id) == [1, 3])
    }

    @Test func releaseDateSortUsesDigitalThenPhysicalThenCinemas() {
        let movies = [
            Movie(id: 1, title: "Cinema only", inCinemas: date("2026-06-01T00:00:00Z")),
            Movie(id: 2, title: "Digital", inCinemas: date("2025-01-01T00:00:00Z"), digitalRelease: date("2026-09-01T00:00:00Z")),
            Movie(id: 3, title: "Physical", physicalRelease: date("2026-03-01T00:00:00Z")),
            Movie(id: 4, title: "None"),
        ]
        // Newest release first, undated last.
        #expect(MovieFilter.apply(movies, query: "", filter: .all, sort: .releaseDate, now: now).map(\.id) == [2, 1, 3, 4])
    }

    @Test func queryAndMonitoredFilters() {
        let movies = [Movie(id: 1, title: "Amélie", monitored: false), Movie(id: 2, title: "Arrival", monitored: true)]
        #expect(MovieFilter.apply(movies, query: "amelie", filter: .all, sort: .title, now: now).map(\.id) == [1])
        #expect(MovieFilter.apply(movies, query: "", filter: .monitored, sort: .title, now: now).map(\.id) == [2])
        #expect(MovieFilter.apply(movies, query: "", filter: .unmonitored, sort: .title, now: now).map(\.id) == [1])
    }
}
