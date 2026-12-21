import Core
import SwiftUI

/// Settings › Notifications: a switch for every notification kind.
struct NotificationsScreen: View {
    @State private var states: [String: Bool] = [:]
    private var watcher: AlertWatcher { .shared }

    var body: some View {
        List {
            Section {
                ForEach(watcher.kinds) { kind in row(kind) }
            } header: {
                Text("Notifications")
            } footer: {
                Text("Foyer checks while it's open, and when iOS wakes it in the background, which can be hours apart.")
            }
        }
        .navigationTitle("Notifications")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { states = Dictionary(watcher.kinds.map { ($0.id, watcher.settings.isOn($0)) }, uniquingKeysWith: { first, _ in first }) }
    }

    private func row(_ kind: AlertKind) -> some View {
        Toggle(isOn: Binding(
            get: { states[kind.id] ?? watcher.settings.isOn(kind) },
            set: { on in
                states[kind.id] = on
                watcher.set(kind, on: on)
            }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                Text(kind.title)
                if let footer = kind.footer {
                    Text(footer)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}
