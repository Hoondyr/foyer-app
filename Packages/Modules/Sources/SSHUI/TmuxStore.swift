import Core
import Foundation
import SSHCore
import SharedUI
import SwiftUI
import TerminalUI

/// The tmux sessions running on each SSH host, for the Terminal tile's count and
/// its picker.
@MainActor
@Observable
final class TmuxStore {
    static let shared = TmuxStore()
    private(set) var sessions: [UUID: [TmuxSession]] = [:]
    /// Hosts known to have no tmux.
    private(set) var missing: Set<UUID> = []
    /// A tmux session waiting for "Close tmux Session?" from the tile's long-press menu.
    var pendingClose: PendingClose?

    struct PendingClose: Identifiable, Hashable {
        let instance: UUID
        let name: String
        var id: String { "\(instance) \(name)" }
    }

    func count(for id: UUID) -> Int { sessions[id]?.count ?? 0 }
    func isInstalled(on id: UUID) -> Bool { !missing.contains(id) }

    func set(_ running: [TmuxSession], installed: Bool = true, for id: UUID) {
        sessions[id] = running
        if installed { missing.remove(id) } else { missing.insert(id) }
    }

    func refresh(instance: ServiceInstance, address: @escaping @Sendable @MainActor () -> URL) async {
        let client = SSHCommandClient(instance: instance, address: address)
        if let output = try? await client.run(Tmux.listWithCheckCommand) {
            let installed = !output.contains("@@none")
            set(installed ? Tmux.parse(output) : [], installed: installed, for: instance.id)
        }
        await client.close()
    }

    /// Ends a session on the server, then reads the list again. Returns an error to show, or nil.
    func close(_ name: String, instance: ServiceInstance, address: @escaping @Sendable @MainActor () -> URL) async -> String? {
        let client = SSHCommandClient(instance: instance, address: address)
        var failure: String?
        do {
            _ = try await client.run(Tmux.closeCommand(name), dropOnError: false)
            // A Foyer terminal attached to it would only show "Disconnected", and come back if
            // a new session got the same name.
            TerminalSessions.shared.closeAll(forKey: SSHTransport(instance: instance, address: address, tmux: name).key)
        } catch {
            failure = SSHCommandClient.message(for: error, instance: instance)
        }
        await client.close()
        await refresh(instance: instance, address: address)
        return failure
    }
}

/// The Terminal tile's red count: open terminals plus tmux sessions running on the server,
/// so a tmux session counts like a terminal. It also hangs the "Close tmux
/// Session?" question from the tile's long-press menu.
struct SSHTerminalBadge: View {
    let instance: ServiceInstance
    @Environment(AppEnvironment.self) private var environment
    @Environment(FeedbackCenter.self) private var feedback
    /// The name in the question, kept while the dialog animates away.
    @State private var asking = ""

    var body: some View {
        let store = TmuxStore.shared
        SessionCountBadge(key: SSHTransport.key(for: instance), extra: store.count(for: instance.id))
            .task { await store.refresh(instance: instance, address: environment.sshAddress(for: instance)) }
            .confirmationDialog(
                "Close \(asking)?",
                isPresented: Binding(
                    get: { store.pendingClose?.instance == instance.id },
                    set: { if !$0, store.pendingClose?.instance == instance.id { store.pendingClose = nil } }
                ),
                titleVisibility: .visible,
                presenting: store.pendingClose
            ) { pending in
                Button("Close tmux Session", role: .destructive) {
                    Task {
                        if let failure = await store.close(pending.name, instance: instance, address: environment.sshAddress(for: instance)) {
                            feedback.fail(failure)
                        } else {
                            feedback.succeed("Closed \(pending.name)")
                        }
                    }
                }
            } message: { _ in
                Text("It stops on the server, with anything still running in it.")
            }
            .onChange(of: store.pendingClose) { _, pending in
                if let pending, pending.instance == instance.id { asking = pending.name }
            }
    }
}

/// The Terminal tile's long-press items: Close for open terminals, then the running tmux
/// sessions, each asking before it ends one on the server.
struct SSHTerminalMenu: View {
    let instance: ServiceInstance

    var body: some View {
        SessionMenuItems(key: SSHTransport.key(for: instance))
        let running = TmuxStore.shared.sessions[instance.id] ?? []
        if !running.isEmpty {
            Section("tmux") {
                ForEach(running) { session in
                    Button("Close \(session.name)", systemImage: "xmark.circle", role: .destructive) {
                        TmuxStore.shared.pendingClose = .init(instance: instance.id, name: session.name)
                    }
                }
            }
        }
    }
}

/// The Terminal tile's picker, shown when there is more than one choice:
/// open terminals, running tmux sessions, New Terminal and New tmux Session.
struct SSHTerminalPicker: View {
    let instance: ServiceInstance
    let open: @MainActor (AnyView) -> Void
    @Environment(AppEnvironment.self) private var environment
    @Environment(FeedbackCenter.self) private var feedback
    @Environment(\.dismiss) private var dismiss
    @State private var closing: TmuxSession?

    /// The sheet to show, or nil when there's nothing to choose between.
    @MainActor
    static func ifNeeded(instance: ServiceInstance, open: @escaping @MainActor (AnyView) -> Void) -> AnyView? {
        let terminals = TerminalSessions.shared.count(forKey: SSHTransport.key(for: instance))
        guard TerminalPicker.isNeeded(openTerminals: terminals, tmuxSessions: TmuxStore.shared.count(for: instance.id)) else { return nil }
        return AnyView(SSHTerminalPicker(instance: instance, open: open))
    }

    var body: some View {
        let store = TmuxStore.shared
        let terminals = TerminalPicker.terminals(in: TerminalSessions.shared.list.sessions, key: SSHTransport.key(for: instance))
        let running = store.sessions[instance.id] ?? []
        NavigationStack {
            List {
                if !terminals.isEmpty {
                    Section("Open") {
                        ForEach(terminals, id: \.id) { terminal in
                            row(terminal.title, systemImage: "terminal") {
                                open(AnyView(SSHScreens.terminal(instance: instance, session: terminal.id)))
                            }
                        }
                    }
                }
                if !running.isEmpty {
                    Section("tmux") {
                        ForEach(running) { session in
                            row(session.name, detail: session.windows == 1 ? "1 window" : "\(session.windows) windows",
                                systemImage: "rectangle.split.3x1") {
                                open(AnyView(SSHScreens.tmuxTerminal(instance: instance, name: session.name)))
                            }
                            .contextMenu {
                                Button("Close tmux Session", systemImage: "xmark.circle", role: .destructive) { closing = session }
                            }
                            .confirmation("Close \(session.name)?", for: session, pending: $closing) { pending in
                                Button("Close tmux Session", role: .destructive) {
                                    Task {
                                        if let failure = await store.close(pending.name, instance: instance, address: environment.sshAddress(for: instance)) {
                                            feedback.fail(failure)
                                        } else {
                                            feedback.succeed("Closed \(pending.name)")
                                        }
                                    }
                                }
                            } message: { _ in
                                Text("It stops on the server, with anything still running in it.")
                            }
                        }
                    }
                }
                Section {
                    row("New Terminal", systemImage: "plus") {
                        open(AnyView(SSHScreens.newTerminal(instance: instance)))
                    }
                    if store.isInstalled(on: instance.id) {
                        row("New tmux Session", systemImage: "plus.rectangle.on.rectangle") {
                            let name = Tmux.nextName(existing: running.map(\.name))
                            open(AnyView(SSHScreens.tmuxTerminal(instance: instance, name: name)))
                        }
                    }
                }
            }
            .navigationTitle("Terminal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetCancelButton { dismiss() } }
            }
            .task { await store.refresh(instance: instance, address: environment.sshAddress(for: instance)) }
            .feedbackBanner()
        }
    }

    private func row(_ title: String, detail: String? = nil, systemImage: String, action: @escaping @MainActor () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Label(title, systemImage: systemImage)
                Spacer()
                if let detail {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .contentShape(Rectangle())
        }
        .tint(.primary)
    }
}
