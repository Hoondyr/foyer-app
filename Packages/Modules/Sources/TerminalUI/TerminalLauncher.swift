import SSHCore
import SharedUI
import SwiftUI

/// Keeps terminal sessions through short trips to the background and reconnects the ones
/// that dropped when the app comes back. Draws nothing.
public struct TerminalLifecycle: View {
    @Environment(\.scenePhase) private var scenePhase

    public init() {}

    public var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .background: TerminalSessions.shared.enteredBackground()
                case .active: TerminalSessions.shared.becameActive()
                default: break
                }
            }
    }
}

/// Close for a Terminal tile's long-press menu; nothing when none are open. One terminal:
/// Close Session. More: a Close menu with each terminal, then Close All.
/// No extra question: the long press is the deliberate step.
public struct SessionMenuItems: View {
    let key: String

    public init(key: String) {
        self.key = key
    }

    public var body: some View {
        let sessions = TerminalSessions.shared
        let open = TerminalPicker.terminals(in: sessions.list.sessions, key: key)
        if open.count == 1 {
            Button("Close Session", systemImage: "xmark.circle", role: .destructive) {
                sessions.closeAll(forKey: key)
            }
        } else if open.count > 1 {
            Menu("Close Sessions", systemImage: "xmark.circle") {
                ForEach(open, id: \.id) { terminal in
                    Button(terminal.title, systemImage: "terminal") { sessions.close(id: terminal.id) }
                }
                Divider()
                Button("Close All", systemImage: "xmark.circle", role: .destructive) {
                    sessions.closeAll(forKey: key)
                }
            }
        }
    }
}

/// The red count of open sessions on a Terminal tile; nothing when there are none.
public struct SessionCountBadge: View {
    let key: String
    /// Sessions counted elsewhere (tmux sessions running on the server).
    let extra: Int

    public init(key: String, extra: Int = 0) {
        self.key = key
        self.extra = extra
    }

    public var body: some View {
        let count = TerminalSessions.shared.count(forKey: key) + extra
        if count > 0 {
            Text("\(count)")
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(.white)
                .frame(minWidth: 20, minHeight: 20)
                .padding(.horizontal, count > 9 ? 4 : 0)
                .background(.red, in: Capsule())
                .accessibilityLabel("\(count) open")
        }
    }
}

/// Opens a place's terminal from a tile or shortcut: its last session, or a new one.
/// Back closes the session. The More menu
/// has the session switcher, New Terminal, Text Size and Leave Without Closing (not for tmux,
/// whose Back already keeps it running), which goes back and keeps the session open for the
/// Terminal tile's count.
///
/// The bar, title and black background are there from the first frame; the terminal itself is
/// made just after the push animation, so the screen slides in smoothly.
public struct TerminalLauncher: View {
    let transport: any TerminalTransport
    /// Always a new session (a temporary terminal that runs a command), never the last one.
    let fresh: Bool
    /// An open session to show (picked in the Terminal tile's picker), instead of the last one.
    let initial: UUID?
    @State private var session: TerminalSession?
    @State private var askingToClose = false
    @State private var related: [TerminalChoice] = []
    @State private var askingRemoteClose = false
    @State private var renaming = false
    @State private var newName = ""
    @Environment(FeedbackCenter.self) private var feedback
    @Environment(\.dismiss) private var dismiss
    private var sessions: TerminalSessions { .shared }

    static let textSizes: [CGFloat] = [8, 9, 10, 11, 12, 13, 14, 15, 16, 18, 20, 22, 24]

    public init(transport: any TerminalTransport, fresh: Bool = false, initial: UUID? = nil) {
        self.transport = transport
        self.fresh = fresh
        self.initial = initial
    }

    private var mine: [TerminalSession] { sessions.sessions.filter { $0.key == transport.key } }

    public var body: some View {
        Group {
            if let session {
                TerminalScreen(session: session)
            } else {
                Color.black
                    .ignoresSafeArea()
                    .navigationTitle(transport.title)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar(.hidden, for: .tabBar)
            }
        }
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Back", systemImage: "chevron.backward") {
                    // A terminal running a command (Upgrade All) asks first, so Back doesn't stop
                    // it halfway.
                    if let session, session.transport.asksBeforeClosing, session.isConnected {
                        askingToClose = true
                        return
                    }
                    if let session { sessions.close(session) }
                    dismiss()
                }
                .accessibilityHint("Closes the session")
                .confirmationDialog("Close This Terminal?", isPresented: $askingToClose, titleVisibility: .visible) {
                    Button("Close Terminal", role: .destructive) {
                        if let session { sessions.close(session) }
                        dismiss()
                    }
                    Button("Leave Without Closing") { dismiss() }
                } message: {
                    Text("Closing stops whatever is still running in it.")
                }
            }
            if let session {
                ToolbarItem(placement: .topBarTrailing) {
                    more(current: session)
                        .confirmationDialog(
                            "\(session.transport.remoteCloseTitle ?? "Close")?", isPresented: $askingRemoteClose, titleVisibility: .visible
                        ) {
                            Button(session.transport.remoteCloseTitle ?? "Close", role: .destructive) {
                                Task { await closeRemote(session) }
                            }
                        } message: {
                            Text("It stops on the server, with anything still running in it.")
                        }
                }
            }
        }
        // The related sessions (tmux) for the More menu, read again whenever the session changes.
        .task(id: session?.id) {
            // Once the session is there: before that it would open a second connection.
            guard let session else { return }
            related = await session.transport.related()
        }
        .task {
            guard session == nil || !sessions.sessions.contains(where: { $0 === session }) else {
                sessions.shown = session?.id
                return
            }
            try? await Task.sleep(for: .milliseconds(350))
            // Back during the wait: open nothing (a command terminal would still run its command).
            guard !Task.isCancelled else { return }
            if let initial, let picked = sessions.sessions.first(where: { $0.id == initial }) {
                show(picked)
            } else {
                show(fresh ? sessions.open(transport, shown: true) : sessions.reopen(transport, shown: true))
            }
        }
        .onDisappear {
            if sessions.shown == session?.id { sessions.shown = nil }
        }
        .alert(session?.transport.renameTitle ?? "Rename", isPresented: $renaming) {
            TextField("Name", text: $newName)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                if let session { Task { await rename(session, to: newName) } }
            }
            .disabled(!(session.map { $0.transport.isValidName(newName)
                && newName.trimmingCharacters(in: .whitespaces) != $0.transport.currentName } ?? false))
        }
    }

    /// Renames on the server, then reconnects under the new name.
    private func rename(_ current: TerminalSession, to name: String) async {
        let name = name.trimmingCharacters(in: .whitespaces)
        do {
            let renamed = try await current.transport.renamed(to: name)
            sessions.close(current)
            show(sessions.open(renamed, shown: true))
            feedback.succeed("Renamed to \(name)")
        } catch {
            feedback.fail(current.transport.message(for: error))
        }
    }

    private func closeRemote(_ session: TerminalSession) async {
        do {
            try await session.transport.closeRemote()
            sessions.close(session)
            dismiss()
        } catch {
            feedback.fail(session.transport.message(for: error))
        }
    }

    private func show(_ next: TerminalSession) {
        sessions.shown = next.id
        session = next
    }

    private func more(current: TerminalSession) -> some View {
        MoreMenu {
            let mine = mine
            if mine.count > 1 {
                Section("Terminals") {
                    ForEach(Array(mine.enumerated()), id: \.element.id) { index, other in
                        Button {
                            show(other)
                        } label: {
                            if other === current {
                                Label("Terminal \(index + 1)", systemImage: "checkmark")
                            } else {
                                Text("Terminal \(index + 1)")
                            }
                        }
                    }
                }
            }
            Button("New Terminal", systemImage: "plus") { show(sessions.open(transport.withoutCommand(), shown: true)) }
            Picker(selection: Binding(get: { current.fontSize }, set: { current.setFontSize($0) })) {
                ForEach(Self.textSizes, id: \.self) { size in
                    Text("\(Int(size)) pt").tag(size)
                }
            } label: {
                Label("Text Size", systemImage: "textformat.size")
            }
            .pickerStyle(.menu)
            if !related.isEmpty {
                Section(current.transport.relatedTitle ?? transport.relatedTitle ?? "") {
                    ForEach(related) { choice in
                        Button(choice.title, systemImage: choice.systemImage) {
                            show(sessions.reopen(choice.transport, shown: true))
                        }
                    }
                }
            }
            if current.transport.offersLeaveWithoutClosing {
                Button("Leave Without Closing", systemImage: "arrow.uturn.backward") { dismiss() }
            }
            if let title = current.transport.renameTitle {
                Button(title, systemImage: "pencil") {
                    newName = current.transport.currentName
                    renaming = true
                }
            }
            if let title = current.transport.remoteCloseTitle {
                Divider()
                Button(title, systemImage: "xmark.circle", role: .destructive) { askingRemoteClose = true }
            }
        }
    }
}
