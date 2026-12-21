import Testing
@testable import Core

@Suite struct HomeLayoutTests {
    @Test func defaultOrderIsBySlot() {
        let r = HomeLayout.arrange(slots: [("services", 700), ("upcoming", 100), ("storage", 300)], layout: TileLayout())
        #expect(r.shown == ["upcoming", "storage", "services"])
        #expect(r.hidden.isEmpty)
    }

    @Test func savedOrderWinsAndHiddenSplitOut() {
        let layout = TileLayout(order: ["services", "upcoming", "storage"], hidden: ["storage"])
        let r = HomeLayout.arrange(slots: [("upcoming", 100), ("storage", 300), ("services", 700)], layout: layout)
        #expect(r.shown == ["services", "upcoming"])
        #expect(r.hidden == ["storage"])
    }

    @Test func newCardLandsAtItsSlotAmongSavedOnes() {
        // Saved before Now Playing existed; it has slot 50, before Upcoming (100).
        let layout = TileLayout(order: ["upcoming", "downloading", "services"])
        let r = HomeLayout.arrange(slots: [("nowPlaying", 50), ("upcoming", 100), ("downloading", 200), ("services", 700)], layout: layout)
        #expect(r.shown == ["nowPlaying", "upcoming", "downloading", "services"])
    }

    @Test func newCardBetweenSavedOnesFollowsSlot() {
        let layout = TileLayout(order: ["services", "upcoming"])
        let r = HomeLayout.arrange(slots: [("upcoming", 100), ("storage", 300), ("services", 700)], layout: layout)
        // Storage (300) goes before the first saved card with a larger slot: Services (700).
        #expect(r.shown == ["storage", "services", "upcoming"])
    }

    @Test func savedKeysWithNoCardAreIgnored() {
        let layout = TileLayout(order: ["gone", "upcoming"], hidden: ["gone"])
        let r = HomeLayout.arrange(slots: [("upcoming", 100)], layout: layout)
        #expect(r.shown == ["upcoming"])
        #expect(r.hidden.isEmpty)
    }
}
