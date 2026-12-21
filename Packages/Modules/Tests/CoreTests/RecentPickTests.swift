import Foundation
import Testing
@testable import Core

@Suite struct RecentPickTests {
    let sonarr = makeInstance("S")
    let radarr = makeInstance("R", kind: "radarr")
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func imported(_ instance: ServiceInstance, _ id: Int, daysAgo: Double, media: Int?, episode: String? = nil, event: HistoryEvent = .imported) -> HistoryItem {
        HistoryItem(
            id: "\(instance.kindID)-h-\(id)", serverID: id, event: event,
            date: now.addingTimeInterval(-daysAgo * 86_400), mediaTitle: "Media \(media ?? id)", episode: episode,
            sourceTitle: "Release \(id)", quality: nil, source: nil, details: [],
            instanceID: instance.id, kindID: instance.kindID, mediaID: media
        )
    }

    @Test func keepsImportsFromTheLastWeekNewestFirst() {
        let items = [
            imported(radarr, 1, daysAgo: 3, media: 10),
            imported(sonarr, 2, daysAgo: 1, media: 20),
            imported(sonarr, 3, daysAgo: 8, media: 30),
            imported(radarr, 4, daysAgo: 0.5, media: 40, event: .grabbed),
        ]
        #expect(RecentPick.pick(items, now: now).map(\.item.serverID) == [2, 1])
    }

    @Test func foldsOneSeriesEpisodes() {
        let items = [
            imported(sonarr, 1, daysAgo: 2, media: 7, episode: "S01E01"),
            imported(sonarr, 2, daysAgo: 1, media: 7, episode: "S01E02"),
            imported(sonarr, 3, daysAgo: 1.5, media: 8, episode: "S02E05"),
        ]
        let entries = RecentPick.pick(items, now: now)
        #expect(entries.map(\.item.serverID) == [2, 3])
        #expect(entries.map(\.count) == [2, 1])
        #expect(entries.map(\.subtitle) == ["2 episodes", "S02E05"])
    }

    @Test func reimportsCountOnce() {
        // Each episode imported twice (an upgrade): still 2 episodes, not 4.
        let items = [
            imported(sonarr, 1, daysAgo: 1, media: 7, episode: "S01E01 · One"),
            imported(sonarr, 2, daysAgo: 1.1, media: 7, episode: "S01E02 · Two"),
            imported(sonarr, 3, daysAgo: 1.2, media: 7, episode: "S01E01 · One"),
            imported(sonarr, 4, daysAgo: 1.3, media: 7, episode: "S01E02 · Two"),
        ]
        let entries = RecentPick.pick(items, now: now)
        #expect(entries.map(\.count) == [2])
        #expect(entries.first?.subtitle == "2 episodes")
    }

    @Test func movieReimportedShowsOnce() {
        let items = [imported(radarr, 1, daysAgo: 1, media: 5), imported(radarr, 2, daysAgo: 2, media: 5)]
        #expect(RecentPick.pick(items, now: now).map(\.count) == [1])
    }

    @Test func sameIDOnTwoServersStaysApart() {
        let other = makeInstance("S2")
        let items = [imported(sonarr, 1, daysAgo: 1, media: 7), imported(other, 2, daysAgo: 1, media: 7)]
        #expect(RecentPick.pick(items, now: now).count == 2)
    }

    @Test func capsAtTwenty() {
        let items = (1...30).map { imported(radarr, $0, daysAgo: Double($0) / 10, media: $0) }
        #expect(RecentPick.pick(items, now: now).count == RecentPick.limit)
        #expect(RecentPick.limit == 20)
    }

    @Test func dayLabelsLookBack() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 10))!
        func label(_ daysAgo: Int) -> String {
            RecentPick.dayLabel(for: calendar.date(byAdding: .day, value: -daysAgo, to: now)!, now: now, calendar: calendar)
        }
        #expect(label(0) == "Today")
        #expect(label(1) == "Yesterday")
        #expect(label(2) == "Thu")
        #expect(label(6) == "Sun")
        #expect(label(7) == "Dec 12")
    }
}
