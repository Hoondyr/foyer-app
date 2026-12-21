import Foundation
import Testing
@testable import Core

@Suite struct HomeGlanceTests {
    var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/London")!
        c.locale = Locale(identifier: "en_US_POSIX")
        return c
    }

    /// Saturday 19 December 2026, 10:00 in London.
    var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 10))! }

    func event(_ id: String, dayOffset: Int, hour: Int = 20) -> CalendarEvent {
        let day = calendar.date(byAdding: .day, value: dayOffset, to: calendar.startOfDay(for: now))!
        let date = calendar.date(byAdding: .hour, value: hour, to: day)!
        return CalendarEvent(id: id, date: date, title: id, subtitle: nil, detail: nil, poster: nil, hasFile: false,
                             instanceID: UUID(), kindID: "sonarr")
    }

    func days(_ events: [CalendarEvent]) -> [CalendarDay] {
        Dictionary(grouping: events) { calendar.startOfDay(for: $0.date) }
            .map { CalendarDay(id: $0.key, events: $0.value.sorted { $0.date < $1.date }) }
            .sorted { $0.id < $1.id }
    }

    @Test func pickStartsTodayAndCapsAt20() {
        let events = (-1...20).flatMap { [event("a\($0)", dayOffset: $0, hour: 8), event("b\($0)", dayOffset: $0, hour: 21)] }
        let picked = UpcomingPick.pick(days(events), now: now, calendar: calendar)
        // Days 0 to 20 hold 42 events; the first 20 are kept.
        #expect(picked.count == 20)
        #expect(picked.first?.id == "a0")
        #expect(picked == picked.sorted { $0.date < $1.date })
    }

    @Test func pickDropsAfter30Days() {
        // The same 30 days the Calendar tab loads first.
        let picked = UpcomingPick.pick(days([event("in", dayOffset: 30), event("out", dayOffset: 31)]), now: now, calendar: calendar)
        #expect(picked.map(\.id) == ["in"])
    }

    @Test func pickKeepsEarlierToday() {
        // A release at 08:00 today, before "now", still shows (it may be downloaded already).
        let picked = UpcomingPick.pick(days([event("morning", dayOffset: 0, hour: 8)]), now: now, calendar: calendar)
        #expect(picked.map(\.id) == ["morning"])
    }

    @Test func dayLabels() {
        func label(_ offset: Int) -> String {
            UpcomingPick.dayLabel(for: event("x", dayOffset: offset).date, now: now, calendar: calendar)
        }
        #expect(label(0) == "Today")
        #expect(label(1) == "Tomorrow")
        #expect(label(2) == "Mon")
        #expect(label(6) == "Fri")
        #expect(label(7) == "Dec 26")
        #expect(label(10) == "Dec 29")
        #expect(label(14) == "Jan 2")
    }

    func item(_ id: String, _ status: ActivityStatus) -> ActivityItem {
        ActivityItem(id: id, title: id, subtitle: nil, progress: 0.5, status: status, timeLeft: nil, sizeBytes: 0,
                     message: nil, instanceID: UUID(), kindID: "sonarr")
    }

    @Test func queueGlanceKeepsDownloadingFirst() {
        let glance = QueueGlance(items: [item("q", .queued), item("d1", .downloading), item("d2", .downloading)])
        #expect(glance.rows.map(\.id) == ["d1", "d2", "q"])
        #expect(glance.total == 3)
        #expect(glance.downloading == 2)
    }

    @Test func queueGlanceShowsAtMostThree() {
        let glance = QueueGlance(items: (1...5).map { item("i\($0)", .queued) })
        #expect(glance.rows.count == 3)
        #expect(glance.total == 5)
    }
}
