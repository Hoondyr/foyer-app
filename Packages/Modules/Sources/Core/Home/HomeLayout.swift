import Foundation

/// The order and hiding of Home's cards. Saved as a `TileLayout` under `defaultsKey`, the
/// way machine tiles are.
public enum HomeLayout {
    public static let defaultsKey = "home.layout"

    /// Card ids in the user's order, split into shown and hidden. A card the user has
    /// never placed (a new module's card) goes right before the first placed card with a
    /// larger slot, so it lands near where its slot puts it rather than at the end.
    public static func arrange(slots: [(id: String, slot: Int)], layout: TileLayout) -> (shown: [String], hidden: [String]) {
        let slotByID = Dictionary(slots.map { ($0.id, $0.slot) }, uniquingKeysWith: { a, _ in a })
        var order = layout.order.filter { slotByID[$0] != nil }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        let saved = Set(order)
        let unsaved = slots.filter { !saved.contains($0.id) }.sorted { $0.slot < $1.slot }
        for card in unsaved {
            let index = order.firstIndex { id in saved.contains(id) && (slotByID[id] ?? .max) > card.slot } ?? order.endIndex
            order.insert(card.id, at: index)
        }
        return (order.filter { !layout.hidden.contains($0) }, order.filter { layout.hidden.contains($0) })
    }
}
