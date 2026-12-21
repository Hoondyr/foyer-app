import SwiftUI

/// The switch between Library sections, handed to the section that is showing.
public struct LibrarySwitch: Equatable {
    public struct Option: Identifiable, Equatable, Sendable {
        public let id: String
        public let title: String
    }

    public let options: [Option]
    public let current: String
    private let select: (String) -> Void

    init(options: [Option], current: String, select: @escaping (String) -> Void) {
        self.options = options
        self.current = current
        self.select = select
    }

    public var selection: Binding<String> {
        Binding(get: { current }, set: { select($0) })
    }

    /// What it shows, not the action: a fresh closure on every redraw would otherwise count as
    /// a change and redraw both Library lists.
    public static func == (lhs: LibrarySwitch, rhs: LibrarySwitch) -> Bool {
        lhs.options == rhs.options && lhs.current == rhs.current
    }
}

extension EnvironmentValues {
    /// The Library switch, or nil outside the Library or when there is only one section.
    @Entry public var librarySwitch: LibrarySwitch?
    /// False for a Library section kept alive behind the one that is showing.
    @Entry public var isLibrarySectionActive = true
    /// Goes up each time the Library tab is tapped while shown; the shown section returns to its list.
    @Entry public var libraryPopToRoot = 0
    /// Set by a Library root: pushes a route onto its navigation path. Menu buttons use this
    /// instead of `navigationDestination(item:)`, whose screen SwiftUI kept rebuilding once a
    /// row on it pushed a route onto the path (Missing reloaded over and over).
    @Entry public var libraryPush: @MainActor (any Hashable) -> Void = { _ in }
}

/// The Library tab: one service at a time, with a switch at the top of its list. Every opened
/// section keeps its navigation stack, so switching back returns to the same place.
public struct LibraryScreen: View {
    private let sections: [LibrarySection]
    @AppStorage("library.section") private var saved = ""

    public init(sections: [LibrarySection]) {
        self.sections = sections
    }

    private var shown: String? {
        LibrarySelection.resolve(saved: saved, available: sections.map(\.id))
    }

    public var body: some View {
        if sections.isEmpty {
            ContentUnavailableView("No Services", systemImage: "books.vertical", description: Text("Add a server in Settings."))
        } else {
            let current = shown
            let switcher = sections.count > 1
                ? LibrarySwitch(options: sections.map { .init(id: $0.id, title: $0.title) }, current: current ?? "") { switchTo($0) }
                : nil
            ZStack {
                // Every section is built up front, so the first switch to one doesn't stutter
                // while it builds and loads.
                ForEach(sections) { section in
                    let isShown = section.id == current
                    section.content
                        .opacity(isShown ? 1 : 0)
                        // The shown section must be on top: a hidden section's navigation bar can
                        // still take taps, which sent the Series server menu to Movies' servers.
                        .zIndex(isShown ? 1 : 0)
                        .animation(nil, value: isShown)
                        .allowsHitTesting(isShown)
                        .accessibilityHidden(!isShown)
                        .environment(\.isLibrarySectionActive, isShown)
                        .environment(\.librarySwitch, switcher)
                }
            }
        }
    }

    /// Switches at once, like Queue | History in Activity: no pill slide,
    /// no wait. Each section has its own switch, so an animated change would cross-fade two.
    private func switchTo(_ id: String) {
        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) { saved = id }
    }
}

/// The segmented Library switch, or nothing when there is no switch to show.
public struct LibrarySwitchRow: View {
    @Environment(\.librarySwitch) private var librarySwitch
    @Environment(\.isLibrarySectionActive) private var isActive

    public init() {}

    public var body: some View {
        if let librarySwitch {
            Picker("Library", selection: librarySwitch.selection) {
                ForEach(librarySwitch.options) { Text($0.title).tag($0.id) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            // Each section has its own switch. The tap that switches away hides this one in the
            // middle of its glass animation, and it would come back still stretched. A fresh
            // switch each time the section is shown or hidden starts clean.
            .id(isActive)
        }
    }
}

/// Closes a screen pushed from a Library list's toolbar (Missing, Missing Subtitles) when the
/// Library tab is tapped again. Clearing the root's path alone left these screens open, though
/// it closed a series opened from them.
private struct PopsOnLibraryReselect: ViewModifier {
    @Environment(\.libraryPopToRoot) private var popToRoot
    @Environment(\.isLibrarySectionActive) private var isActive
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content.onChange(of: popToRoot) { if isActive { dismiss() } }
    }
}

extension View {
    /// See `PopsOnLibraryReselect`: put it on a screen a Library list pushes from its toolbar.
    public func popsOnLibraryReselect() -> some View {
        modifier(PopsOnLibraryReselect())
    }
}

extension View {
    /// A control at the top of a plain list: no separator or background, with page margins.
    public func listHeaderRow() -> some View {
        listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 8, trailing: 16))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }

    /// Shows the Library switch above a screen that isn't showing its list yet (loading,
    /// failed or empty), so the user can always switch away.
    public func librarySwitchInset(_ isShown: Bool) -> some View {
        safeAreaInset(edge: .top, spacing: 0) {
            if isShown {
                LibrarySwitchRow()
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }
        }
    }
}
