import Foundation
import Testing
@testable import Core

@Suite struct CalendarAggregatorTests {
    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }

    let range = DateInterval(start: try! Date("2026-12-01T00:00:00Z", strategy: .iso8601), duration: 30 * 86_400)

    @Test func groupsByLocalDay() async throws {
        let a = makeInstance("A")
        let source = FakeCalendarSource(instance: a, events: [
            makeEvent("Late", at: "2026-12-09T03:00:00Z", instance: a),   // Dec 8, 22:00 in New York
            makeEvent("Day", at: "2026-12-09T15:00:00Z", instance: a),    // Dec 9, 10:00 in New York
        ])
        let result = await CalendarAggregator.load(sources: [source], range: range, calendar: calendar)
        #expect(result.days.count == 2)
        let first = calendar.dateComponents([.month, .day], from: try #require(result.days.first).id)
        let second = calendar.dateComponents([.month, .day], from: try #require(result.days.last).id)
        #expect(first.month == 12 && first.day == 8)
        #expect(second.month == 12 && second.day == 9)
        #expect(result.days[0].events.map(\.title) == ["Late"])
        #expect(result.failures.isEmpty)
    }

    @Test func sortsWithinDayByTimeThenTitle() async {
        let a = makeInstance("A")
        let b = makeInstance("B", kind: "radarr")
        let sources: [any CalendarSource] = [
            FakeCalendarSource(instance: a, events: [
                makeEvent("Zulu", at: "2026-12-10T18:00:00Z", instance: a),
                makeEvent("Beta", at: "2026-12-10T20:00:00Z", instance: a),
            ]),
            FakeCalendarSource(instance: b, events: [
                makeEvent("Alpha", at: "2026-12-10T18:00:00Z", instance: b),
            ]),
        ]
        let result = await CalendarAggregator.load(sources: sources, range: range, calendar: calendar)
        #expect(result.days.count == 1)
        #expect(result.days.first?.events.map(\.title) == ["Alpha", "Zulu", "Beta"])
    }

    @Test func daysAreChronological() async {
        let a = makeInstance("A")
        let source = FakeCalendarSource(instance: a, events: [
            makeEvent("Later", at: "2026-12-20T18:00:00Z", instance: a),
            makeEvent("Sooner", at: "2026-12-05T18:00:00Z", instance: a),
        ])
        let result = await CalendarAggregator.load(sources: [source], range: range, calendar: calendar)
        #expect(result.days.flatMap(\.events).map(\.title) == ["Sooner", "Later"])
    }

    @Test func partialFailure() async {
        let a = makeInstance("A")
        let b = makeInstance("B", kind: "radarr")
        let sources: [any CalendarSource] = [
            FakeCalendarSource(instance: a, events: [
                makeEvent("One", at: "2026-12-10T18:00:00Z", instance: a),
                makeEvent("Two", at: "2026-12-11T18:00:00Z", instance: a),
            ]),
            FakeCalendarSource(instance: b, error: .unauthorized),
        ]
        let result = await CalendarAggregator.load(sources: sources, range: range, calendar: calendar)
        #expect(result.days.flatMap(\.events).count == 2)
        #expect(result.failures == [SourceFailure(instance: b, error: .unauthorized)])
    }

    @Test func noSourcesGivesEmptyResult() async {
        let result = await CalendarAggregator.load(sources: [], range: range, calendar: calendar)
        #expect(result.days.isEmpty && result.failures.isEmpty)
    }
}

@Suite struct CalendarPagingTests {
    @Test func growsByThirtyUpToAYear() {
        #expect(CalendarPaging.next(after: 30) == 60)
        #expect(CalendarPaging.next(after: 350) == 365)
        #expect(CalendarPaging.next(after: 365) == nil)
    }
}
