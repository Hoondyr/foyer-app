import Core
import SSHCore
import SharedUI
import SwiftUI

/// The server's tmux sessions. A tap opens a terminal attached to the session;
/// long-press to Rename or Close it. Leaving a tmux terminal never closes the session.
struct TmuxScreen: View {
    let instance: ServiceInstance
    @Environment(AppEnvironment.self) private var environment
    @Environment(FeedbackCenter.self) private var feedback
    @State private var sessions: [TmuxSession]?
    @State private var installed = true
    @State private var error: String?
    @State private var attempt = 0
    @State private var opened: String?
    @State private var renaming: TmuxSession?
    @State private var newName = ""
    @State private var closing: TmuxSession?

    var body: some View {
        content
            .navigationTitle("tmux")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if installed, sessions != nil {
                    ToolbarItem(placement: .primaryAction) {
                        Button("New tmux Session", systemImage: "plus") {
                            opened = Tmux.nextName(existing: sessions?.map(\.name) ?? [])
                        }
                    }
                }
            }
            .task(id: attempt) { await load() }
            .refreshable { await load() }
            // Back from a terminal: the list may have changed there.
            .onChange(of: opened) { _, now in
                if now == nil { attempt += 1 }
            }
            .navigationDestination(item: $opened) { name in
                SSHScreens.tmuxTerminal(instance: instance, name: name)
            }
            .alert("Rename tmux Session", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Name", text: $newName)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                Button("Cancel", role: .cancel) { renaming = nil }
                Button("Save") {
                    if let session = renaming { Task { await rename(session, to: newName) } }
                }
                .disabled(!Tmux.isValidName(newName))
            } message: {
                Text("Names can't contain a dot or a colon.")
            }
    }

    @ViewBuilder private var content: some View {
        if let error {
            ToolErrorView(title: "Couldn't Load tmux Sessions", message: error) {
                self.error = nil
                attempt += 1
            }
        } else if !installed {
            ContentUnavailableView("tmux Isn't Installed", systemImage: "rectangle.split.3x1",
                                   description: Text("Install tmux on \(instance.name) to keep sessions running after you leave."))
        } else if let sessions {
            if sessions.isEmpty {
                ContentUnavailableView {
                    Label("No tmux Sessions", systemImage: "rectangle.split.3x1")
                } description: {
                    Text("A tmux session keeps running on the server after you leave it.")
                } actions: {
                    Button("New tmux Session") { opened = Tmux.nextName(existing: []) }
                        .buttonStyle(.borderedProminent)
                }
            } else {
                List(sessions) { session in
                    Button { opened = session.name } label: {
                        TmuxRow(session: session)
                    }
                    .tint(.primary)
                    .contextMenu {
                        Button("Rename", systemImage: "pencil") {
                            newName = session.name
                            renaming = session
                        }
                        Divider()
                        Button("Close tmux Session", systemImage: "xmark.circle", role: .destructive) {
                            closing = session
                        }
                    }
                    .confirmation("Close \(session.name)?", for: session, pending: $closing) { pending in
                        Button("Close tmux Session", role: .destructive) {
                            Task { await close(pending) }
                        }
                    } message: { _ in
                        Text("Everything running in it stops.")
                    }
                }
            }
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var address: @Sendable @MainActor () -> URL { environment.sshAddress(for: instance) }

    private func load() async {
        let client = SSHCommandClient(instance: instance, address: address)
        do {
            let output = try await client.run(Tmux.listWithCheckCommand)
            installed = !output.contains("@@none")
            let parsed = installed ? Tmux.parse(output) : []
            sessions = parsed
            error = nil
            TmuxStore.shared.set(parsed, installed: installed, for: instance.id)
        } catch {
            self.error = SSHCommandClient.message(for: error, instance: instance)
        }
        await client.close()
    }

    /// Runs a tmux command, then reads the list again. tmux's own complaint, if any, is shown.
    private func change(_ command: String, done: String) async {
        let client = SSHCommandClient(instance: instance, address: address)
        do {
            let output = try await client.run(command + " 2>&1; echo \"@@exit $?\"", dropOnError: false)
            let lines = output.split(whereSeparator: \.isNewline).map(String.init)
            if lines.last == "@@exit 0" {
                feedback.succeed(done)
            } else {
                let message = lines.dropLast().joined(separator: " ")
                feedback.fail(message.isEmpty ? "tmux refused" : message)
            }
        } catch {
            feedback.fail(SSHCommandClient.message(for: error, instance: instance))
        }
        await client.close()
        await load()
    }

    private func rename(_ session: TmuxSession, to name: String) async {
        renaming = nil
        let name = name.trimmingCharacters(in: .whitespaces)
        guard name != session.name else { return }
        await change(Tmux.renameCommand(session.name, to: name), done: "Renamed to \(name)")
    }

    private func close(_ session: TmuxSession) async {
        await change(Tmux.killCommand(session.name), done: "Closed \(session.name)")
    }
}

private struct TmuxRow: View {
    let session: TmuxSession

    var body: some View {
        HStack {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.name)
                    Text(session.windows == 1 ? "1 window" : "\(session.windows) windows")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: "rectangle.split.3x1")
            }
            Spacer()
            if session.attached > 0 {
                Text("Attached")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
    }
}
