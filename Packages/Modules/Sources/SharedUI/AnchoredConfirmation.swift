import SwiftUI

extension View {
    /// A confirmation that points at this view (a row, a card, a button), shown while `pending`
    /// holds `item`. On iPhone a confirmation dialog is a popover from the view it hangs on, so one
    /// hung on a whole screen points at a random spot near the top.
    /// Hang it on what was tapped.
    public func confirmation<Item: Identifiable, Actions: View, Message: View>(
        _ title: String,
        for item: Item,
        pending: Binding<Item?>,
        @ViewBuilder actions: @escaping (Item) -> Actions,
        @ViewBuilder message: @escaping (Item) -> Message
    ) -> some View {
        confirmationDialog(
            title,
            isPresented: Binding(
                get: { pending.wrappedValue?.id == item.id },
                set: { if !$0, pending.wrappedValue?.id == item.id { pending.wrappedValue = nil } }
            ),
            titleVisibility: .visible,
            presenting: pending.wrappedValue,
            actions: actions,
            message: message
        )
    }

    /// The same, without a message.
    public func confirmation<Item: Identifiable, Actions: View>(
        _ title: String,
        for item: Item,
        pending: Binding<Item?>,
        @ViewBuilder actions: @escaping (Item) -> Actions
    ) -> some View {
        confirmation(title, for: item, pending: pending, actions: actions, message: { _ in EmptyView() })
    }
}
