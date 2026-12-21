import Core
import PortainerCore
import SharedUI
import SwiftUI

/// What a container action needs to ask before it runs.
enum PendingAction: Identifiable, Equatable {
    case recreate(DockerContainer)
    case rename(DockerContainer)
    case remove(DockerContainer)
    case kill(DockerContainer)

    var id: String {
        switch self {
        case let .recreate(container): "recreate-\(container.id)"
        case let .rename(container): "rename-\(container.id)"
        case let .remove(container): "remove-\(container.id)"
        case let .kill(container): "kill-\(container.id)"
        }
    }
}

/// The actions a container's state allows, for long-press menus and the container screen.
struct ContainerActionButtons: View {
    let container: DockerContainer
    let run: (ContainerAction) -> Void
    let ask: (PendingAction) -> Void

    var body: some View {
        if container.state.isRunning {
            if container.state == .paused {
                Button("Resume", systemImage: "play.fill") { run(.resume) }
            } else {
                Button("Stop", systemImage: "stop.fill") { run(.stop) }
                Button("Restart", systemImage: "arrow.triangle.2.circlepath") { run(.restart) }
                Button("Pause", systemImage: "pause.fill") { run(.pause) }
            }
            Button("Kill", systemImage: "xmark.octagon", role: .destructive) { ask(.kill(container)) }
        } else {
            Button("Start", systemImage: "play.fill") { run(.start) }
        }
        Divider()
        Button("Recreate", systemImage: "arrow.triangle.2.circlepath") { ask(.recreate(container)) }
        Button("Rename", systemImage: "pencil") { ask(.rename(container)) }
        Button("Remove", systemImage: "trash", role: .destructive) { ask(.remove(container)) }
    }
}

/// The question before Kill, attached to the row or button it was asked from so it opens there.
struct KillConfirmation: ViewModifier {
    @Binding var pending: PendingAction?
    /// The container this view shows; `nil` answers for any container.
    let container: DockerContainer?
    let kill: @MainActor (DockerContainer) async -> Void

    private var asked: DockerContainer? {
        guard case let .kill(asked) = pending, container == nil || asked.id == container?.id else { return nil }
        return asked
    }

    func body(content: Content) -> some View {
        content.confirmationDialog(
            "Kill this container?",
            isPresented: Binding(get: { asked != nil }, set: { if !$0, asked != nil { pending = nil } }),
            titleVisibility: .visible,
            presenting: asked
        ) { container in
            Button("Kill", role: .destructive) {
                pending = nil
                Task { await kill(container) }
            }
        } message: { _ in
            Text("It stops at once, without a clean shutdown.")
        }
    }
}

/// The questions before Recreate, Rename and Remove.
struct ContainerActionDialogs: ViewModifier {
    @Binding var pending: PendingAction?
    let recreate: @MainActor (DockerContainer, Bool) async -> Void
    let rename: @MainActor (DockerContainer, String) async -> Void
    let remove: @MainActor (DockerContainer, Bool) async -> Void

    init(
        pending: Binding<PendingAction?>,
        recreate: @escaping @MainActor (DockerContainer, Bool) async -> Void,
        rename: @escaping @MainActor (DockerContainer, String) async -> Void,
        remove: @escaping @MainActor (DockerContainer, Bool) async -> Void
    ) {
        _pending = pending
        self.recreate = recreate
        self.rename = rename
        self.remove = remove
    }

    @State private var newName = ""
    @State private var pullImage = true
    @State private var removeVolumes = false

    func body(content: Content) -> some View {
        content
            .sheet(item: Binding(
                get: { if case let .recreate(container) = pending { container } else { nil } },
                set: { if $0 == nil { pending = nil } }
            )) { container in
                RecreateSheet(container: container, pullImage: $pullImage) {
                    pending = nil
                    Task { await recreate(container, pullImage) }
                } cancel: {
                    pending = nil
                }
            }
            .sheet(item: Binding(
                get: { if case let .remove(container) = pending { container } else { nil } },
                set: { if $0 == nil { pending = nil } }
            )) { container in
                RemoveSheet(container: container, removeVolumes: $removeVolumes) {
                    pending = nil
                    Task { await remove(container, removeVolumes) }
                } cancel: {
                    pending = nil
                }
            }
            .alert("Rename Container", isPresented: Binding(
                get: { if case .rename = pending { true } else { false } },
                set: { if !$0 { pending = nil } }
            )) {
                TextField("Name", text: $newName)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Cancel", role: .cancel) { pending = nil }
                Button("Rename") {
                    if case let .rename(container) = pending {
                        let name = newName.trimmingCharacters(in: .whitespaces)
                        Task { await rename(container, name) }
                    }
                    pending = nil
                }
                .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .onChange(of: pending) {
                if case let .rename(container) = pending { newName = container.name }
                if case .recreate = pending { pullImage = true }
                if case .remove = pending { removeVolumes = false }
            }
    }
}

/// Recreate with the same settings, optionally pulling the latest image first.
private struct RecreateSheet: View {
    let container: DockerContainer
    @Binding var pullImage: Bool
    let confirm: () -> Void
    let cancel: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Pull Latest Image", isOn: $pullImage)
                } footer: {
                    Text("\(container.name) is replaced by a new container with the same settings. Anything not kept in a volume or mount is lost.")
                }
            }
            .navigationTitle("Recreate")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetCancelButton(action: cancel) }
                ToolbarItem(placement: .confirmationAction) { Button("Recreate", action: confirm) }
            }
        }
        .presentationDetents([.medium])
    }
}

/// Remove, optionally with the container's anonymous volumes.
private struct RemoveSheet: View {
    let container: DockerContainer
    @Binding var removeVolumes: Bool
    let confirm: () -> Void
    let cancel: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Remove Volumes", isOn: $removeVolumes)
                } footer: {
                    Text("\(container.name) is stopped and deleted. Remove Volumes also deletes its anonymous volumes; named volumes are kept.")
                }
            }
            .navigationTitle("Remove Container")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetCancelButton(action: cancel) }
                ToolbarItem(placement: .destructiveAction) {
                    Button("Remove", role: .destructive, action: confirm)
                }
            }
        }
        .presentationDetents([.medium])
    }
}

extension ContainerAction {
    var working: String {
        switch self {
        case .start: "Starting"
        case .stop: "Stopping"
        case .restart: "Restarting"
        case .kill: "Killing"
        case .pause: "Pausing"
        case .resume: "Resuming"
        }
    }

    var done: String {
        switch self {
        case .start: "Started"
        case .stop: "Stopped"
        case .restart: "Restarted"
        case .kill: "Killed"
        case .pause: "Paused"
        case .resume: "Resumed"
        }
    }
}

extension ContainerState {
    var tint: Color {
        switch self {
        case .running: .green
        case .paused, .restarting, .created: .orange
        case .exited, .dead: .red
        case .removing, .unknown: .gray
        }
    }

    var title: String { rawValue.capitalized }
}

enum PortainerFormat {
    static func bytes(_ value: Double) -> String {
        guard value.isFinite, value >= 0, value < 9e18 else { return "–" }
        return Int64(value).formatted(.byteCount(style: .memory))
    }

    static func speed(_ value: Double) -> String { bytes(value) + "/s" }

    static func percent(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(1))) + "%" }
}
