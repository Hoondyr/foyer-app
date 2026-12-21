import Foundation
import Testing
@testable import Core

@Suite struct NotifyTests {
    private func freshDefaults() -> UserDefaults {
        let name = "notify-tests-\(UUID().uuidString)"
        return UserDefaults(suiteName: name)!
    }

    private func alert(_ id: String) -> AlertItem {
        AlertItem(id: id, title: id, body: "", route: .activity)
    }

    // MARK: Seen store

    @Test func firstCheckOnlyLearns() {
        let store = SeenStore(defaults: freshDefaults())
        #expect(store.diff(key: "imports.a", current: [alert("1"), alert("2")]).isEmpty)
        #expect(store.diff(key: "imports.a", current: [alert("1"), alert("2"), alert("3")]).map(\.id) == ["3"])
        #expect(store.diff(key: "imports.a", current: [alert("2"), alert("3")]).isEmpty)
    }

    @Test func seenItemsNotifyOnce() {
        let defaults = freshDefaults()
        let foreground = SeenStore(defaults: defaults)
        let background = SeenStore(defaults: defaults)
        _ = foreground.diff(key: "imports.a", current: [alert("1")])
        #expect(foreground.diff(key: "imports.a", current: [alert("1"), alert("2")]).map(\.id) == ["2"])
        #expect(background.diff(key: "imports.a", current: [alert("1"), alert("2")]).isEmpty)
    }

    @Test func goneItemNotifiesAgainWhenItReturns() {
        let store = SeenStore(defaults: freshDefaults())
        _ = store.diff(key: "health.a", current: [alert("disk")])
        #expect(store.diff(key: "health.a", current: []).isEmpty)
        #expect(store.diff(key: "health.a", current: [alert("disk")]).map(\.id) == ["disk"])
    }

    @Test func statesReportChangesAfterLearning() {
        let store = SeenStore(defaults: freshDefaults())
        #expect(store.changes(key: "machines.a", states: ["nas": "up", "pi": "up"]).isEmpty)
        let changes = store.changes(key: "machines.a", states: ["nas": "down", "pi": "up", "new": "down"])
        #expect(changes == [StateChange(id: "nas", old: "up", new: "down")])
        #expect(store.changes(key: "machines.a", states: ["nas": "up", "pi": "up", "new": "down"]) == [StateChange(id: "nas", old: "down", new: "up")])
    }

    @Test func turningOnRelearns() {
        let defaults = freshDefaults()
        let store = SeenStore(defaults: defaults)
        let settings = AlertSettings(defaults: defaults)
        _ = store.diff(key: "downloadImported.a", current: [alert("1")])
        settings.set(.downloadImported, on: false, seen: store)
        #expect(!settings.isOn(.downloadImported))
        settings.set(.downloadImported, on: true, seen: store)
        #expect(settings.isOn(.downloadImported))
        #expect(store.diff(key: "downloadImported.a", current: [alert("1"), alert("2")]).isEmpty)
    }

    @Test func defaultsFollowTheKind() {
        let settings = AlertSettings(defaults: freshDefaults())
        #expect(settings.isOn(.downloadImported))
        #expect(!settings.isOn(.downloadStarted))
    }

    // MARK: Grouping

    private func imported(_ episode: String, series: String = "Astartes") -> AlertItem {
        AlertItem(id: "\(series)-\(episode)", title: series, body: "Imported · \(episode)", route: .activity,
                  group: "Sonarr|\(series)", short: episode)
    }

    @Test func seriesEpisodesBecomeOneNotification() {
        let items = (1...5).map { imported("S01E0\($0)") } + [imported("S02E01", series: "Andor")]
        let merged = AlertGrouping.merge(items, verb: "imported")
        #expect(merged.count == 2)
        #expect(merged[0].title == "Astartes")
        #expect(merged[0].body == "5 imported · S01E01, S01E02, S01E03 and 2 more")
        #expect(merged[1] == items[5])
    }

    @Test func ungroupedItemsStayApart() {
        let a = AlertItem(id: "a", title: "NAS Is Offline", body: "", route: .home)
        let b = AlertItem(id: "b", title: "Pi Is Offline", body: "", route: .home)
        #expect(AlertGrouping.merge([a, b], verb: "new") == [a, b])
        let two = AlertGrouping.merge([imported("S01E01"), imported("S01E02")], verb: "imported")
        #expect(two.map(\.body) == ["2 imported · S01E01, S01E02"])
    }

    @Test func shortTakesTheFirstPart() {
        #expect(AlertGrouping.short("S01E05 · Part 5") == "S01E05")
        #expect(AlertGrouping.short(nil) == nil)
    }
}
