import Foundation
import Testing
@testable import Core

@Suite struct TileLayoutTests {
    let defaults = ["charts", "containers", "stacks", "images", "networks", "volumes", "updates"]

    @Test func emptyLayoutKeepsDefaultOrder() {
        let result = TileLayout().arrange(keys: defaults)
        #expect(result.shown == defaults)
        #expect(result.hidden.isEmpty)
    }

    @Test func savedOrderWins() {
        let layout = TileLayout(order: ["updates", "containers", "charts"])
        #expect(TileLayout(order: layout.order).arrange(keys: ["charts", "containers", "updates"]).shown == ["updates", "containers", "charts"])
    }

    @Test func unseenTilesGoLastInDefaultOrder() {
        let layout = TileLayout(order: ["stacks", "charts"])
        #expect(layout.arrange(keys: ["charts", "terminal", "stacks", "tools"]).shown == ["stacks", "charts", "terminal", "tools"])
    }

    @Test func hiddenAreSeparate() {
        var layout = TileLayout()
        layout.hide("volumes")
        layout.hide("networks")
        let result = layout.arrange(keys: defaults)
        #expect(result.shown == ["charts", "containers", "stacks", "images", "updates"])
        #expect(result.hidden == ["networks", "volumes"])
        layout.show("volumes")
        #expect(layout.arrange(keys: defaults).hidden == ["networks"])
    }

    @Test func moveReorders() {
        var layout = TileLayout()
        layout.move(keys: ["a", "b", "c", "d"], from: IndexSet(integer: 3), to: 0)
        #expect(layout.order == ["d", "a", "b", "c"])
        layout.move(keys: ["d", "a", "b", "c"], from: IndexSet(integer: 0), to: 4)
        #expect(layout.arrange(keys: ["a", "b", "c", "d"]).shown == ["a", "b", "c", "d"])
    }

    /// A machine without Fans or Alerts must not lose where the user put them.
    @Test func moveKeepsKeysFromOtherMachines() {
        var layout = TileLayout(order: ["charts", "fans", "alerts", "containers"])
        layout.move(keys: ["charts", "containers"], from: IndexSet(integer: 1), to: 0)
        #expect(layout.arrange(keys: ["charts", "containers"]).shown == ["containers", "charts"])
        #expect(layout.arrange(keys: ["charts", "fans", "alerts", "containers"]).shown == ["containers", "fans", "alerts", "charts"])
    }

    @Test func codableRoundTrip() throws {
        var layout = TileLayout(order: ["b", "a"])
        layout.hide("c")
        let decoded = try JSONDecoder().decode(TileLayout.self, from: JSONEncoder().encode(layout))
        #expect(decoded == layout)
    }
}
