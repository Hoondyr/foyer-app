import Core
import SwiftUI

/// Every Home card with a switch to show it and a handle to drag it into place, like Edit Tiles.
struct EditHomeSheet: View {
    let cards: [HomeCard]
    let store: HomeLayoutStore
    @Environment(\.dismiss) private var dismiss

    /// All cards in the user's order, hidden ones included.
    private var ordered: [HomeCard] {
        let byID = Dictionary(cards.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let all = HomeLayout.arrange(slots: cards.map { (id: $0.id, slot: $0.slot) }, layout: TileLayout(order: store.layout.order))
        return all.shown.compactMap { byID[$0] }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(ordered) { card in
                        Toggle(isOn: Binding(
                            get: { !store.layout.hidden.contains(card.id) },
                            set: { shown in store.update { shown ? $0.show(card.id) : $0.hide(card.id) } }
                        )) {
                            Label(card.title, systemImage: card.systemImage)
                        }
                    }
                    .onMove { source, destination in
                        var ids = ordered.map(\.id)
                        ids.move(fromOffsets: source, toOffset: destination)
                        // Cards not on this list (a server switched off) keep their saved place at the end.
                        store.update { layout in layout.order = ids + layout.order.filter { !ids.contains($0) } }
                    }
                } footer: {
                    Text("Turn cards on or off and drag them into order.")
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Edit Home")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
