import SwiftUI

// Shared pieces that carry the rules in docs/ui/guidelines.md, so screens don't restyle them
// by hand. Use these instead of copying a button from a nearby screen.

/// A sheet's Cancel: an X in `.cancellationAction`. VoiceOver still says "Cancel".
/// Confirm buttons stay words (Save, Add, Apply). Guidelines §2.
public struct SheetCancelButton: View {
    let action: @MainActor () -> Void

    public init(action: @escaping @MainActor () -> Void) {
        self.action = action
    }

    public var body: some View {
        Button("Cancel", systemImage: "xmark", role: .cancel, action: action)
    }
}

/// The overflow menu at the end of a toolbar. Guidelines §1.
public struct MoreMenu<Content: View>: View {
    let content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        Menu("More", systemImage: "ellipsis") { content }
    }
}

/// An up/down/state dot, 8×8 everywhere. Guidelines §8.
public struct StatusDot: View {
    let color: Color

    public init(_ color: Color) {
        self.color = color
    }

    public var body: some View {
        Circle().fill(color).frame(width: 8, height: 8)
    }
}

extension View {
    /// The app's card background: the secondary background with 16-point continuous corners.
    /// Pad the content first (16 for cards, 12 for small grid tiles). Guidelines §8.
    public func foyerCard() -> some View {
        background(.background.secondary, in: .rect(cornerRadius: 16, style: .continuous))
    }

    /// An icon-only action inside a list row or card. Guidelines §3.
    public func rowIconButton() -> some View {
        labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .font(.title3)
    }
}
