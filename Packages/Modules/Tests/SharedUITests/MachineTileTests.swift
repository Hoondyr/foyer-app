import SwiftUI
import Testing
@testable import SharedUI

@MainActor
@Suite struct MachineTileTests {
    func tile(_ title: String, _ order: MachineTile.Order) -> MachineTile {
        MachineTile(id: title, title: title, systemImage: "square", order: order, destination: AnyView(EmptyView()))
    }

    @Test func arrangedByOrderThenTitle() {
        let tiles = [tile("Alerts", .other), tile("Stacks", .stacks), tile("Fans", .other), tile("Charts", .charts), tile("Containers", .containers)]
        #expect(MachineTile.arranged(tiles).map(\.title) == ["Charts", "Containers", "Stacks", "Alerts", "Fans"])
    }
}
