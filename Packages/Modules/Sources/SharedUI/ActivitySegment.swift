import SwiftUI

/// A switch a module adds to Activity after Queue and History (Tracearr's Playing). Shown only
/// while the module has an enabled server.
public struct ActivitySegment: Identifiable {
    /// Namespaced, such as "prowlarr.indexers"; Activity remembers the chosen one by it.
    public let id: String
    public let title: String
    public let systemImage: String
    /// Lower comes first; Queue and History always lead. Tracearr's Playing is 300.
    public let order: Int
    /// The list, given the Activity switch to put as its first row (`listHeaderRow`), as
    /// Queue and History do, so it scrolls with the large title.
    public let content: @MainActor (AnyView) -> AnyView
    /// Toolbar items while this switch is chosen, or nil.
    public let toolbar: AnyView?

    public init(
        id: String, title: String, systemImage: String, order: Int,
        content: @escaping @MainActor (AnyView) -> AnyView, toolbar: AnyView? = nil
    ) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.order = order
        self.content = content
        self.toolbar = toolbar
    }
}
