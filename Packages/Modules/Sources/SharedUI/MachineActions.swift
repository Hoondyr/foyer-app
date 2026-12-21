import SwiftUI

/// A More menu action on the machine screen (Reboot, Shut Down). Always
/// destructive: it asks first, then opens `destination`.
public struct MachineAction: Identifiable {
    public let id: String
    public let title: String
    public let systemImage: String
    public let confirmMessage: String
    public let destination: AnyView

    public init(id: String, title: String, systemImage: String, confirmMessage: String, destination: AnyView) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.confirmMessage = confirmMessage
        self.destination = destination
    }
}

extension View {
    /// The machine screen's More menu, when a module gives it actions.
    public func machineActionsMenu() -> some View {
        modifier(MachineActionsMenu())
    }

    /// A machine screen's title (the machine's name, inline) and its More menu.
    public func machineScreenChrome(title: String) -> some View {
        navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .machineActionsMenu()
    }
}

struct MachineActionsMenu: ViewModifier {
    @Environment(\.machineActions) private var actions
    @State private var asking: String?
    @State private var running: String?

    func body(content: Content) -> some View {
        let current = actions.first { $0.id == asking }
        content
            .toolbar {
                if !actions.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        MoreMenu {
                            Section {
                                ForEach(actions) { action in
                                    Button(action.title, systemImage: action.systemImage, role: .destructive) { asking = action.id }
                                }
                            }
                        }
                        .confirmationDialog(
                            current.map { "\($0.title)?" } ?? "",
                            isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }),
                            titleVisibility: .visible,
                            presenting: current
                        ) { action in
                            Button(action.title, role: .destructive) { running = action.id }
                        } message: { action in
                            Text(action.confirmMessage)
                        }
                    }
                }
            }
            .navigationDestination(item: $running) { id in
                if let action = actions.first(where: { $0.id == id }) {
                    action.destination
                } else {
                    ContentUnavailableView("Server Removed", systemImage: "server.rack")
                }
            }
    }
}
