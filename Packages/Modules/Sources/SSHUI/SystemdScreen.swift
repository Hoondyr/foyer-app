import Core
import SSHCore
import SharedUI
import SwiftUI

/// The server's systemd units: Services, Timers, Sockets or All, with their
/// counts, a state filter, system or user units, and search. Tap a unit for its screen.
struct SystemdScreen: View {
    let instance: ServiceInstance
    @Environment(AppEnvironment.self) private var environment
    @State private var list: SystemdList?
    @State private var unavailable = false
    @State private var error: String?
    @State private var attempt = 0
    @State private var kind: UnitKind? = .service
    @State private var state: UnitStateFilter?
    @State private var user = false
    @State private var search = ""

    struct LoadKey: Hashable {
        let attempt: Int
        let user: Bool
    }

    var body: some View {
        content
            .navigationTitle("Systemd")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu("Filter", systemImage: state == nil && !user ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill") {
                        let counts = SystemdCounts(list?.units.filter { kind == nil || $0.kind == kind } ?? [])
                        Picker("State", selection: $state) {
                            Text("All States").tag(UnitStateFilter?.none)
                            Text("Active (\(counts.active))").tag(UnitStateFilter?.some(.active))
                            Text("Failed (\(counts.failed))").tag(UnitStateFilter?.some(.failed))
                            Text("Inactive (\(counts.inactive))").tag(UnitStateFilter?.some(.inactive))
                            Text("Masked (\(counts.masked))").tag(UnitStateFilter?.some(.masked))
                        }
                        Picker("Units", selection: $user) {
                            Label("System Units", systemImage: "gearshape.2").tag(false)
                            Label("User Units", systemImage: "person").tag(true)
                        }
                    }
                }
            }
            .safeAreaInset(edge: .top) {
                Picker("Kind", selection: $kind) {
                    Text("Services").tag(UnitKind?.some(.service))
                    Text("Timers").tag(UnitKind?.some(.timer))
                    Text("Sockets").tag(UnitKind?.some(.socket))
                    Text("All").tag(UnitKind?.none)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, 8)
                .background(.bar)
            }
            .task(id: LoadKey(attempt: attempt, user: user)) { await load() }
            // The other list's rows would open the wrong kind of unit meanwhile.
            .onChange(of: user) { list = nil }
            .refreshable { await load() }
    }

    @ViewBuilder private var content: some View {
        if let error {
            ToolErrorView(title: "Couldn't Load Units", message: error) {
                self.error = nil
                attempt += 1
            }
        } else if unavailable {
            ContentUnavailableView("Systemd Isn't Available", systemImage: "gearshape.2",
                                   description: Text("\(instance.name) doesn't use systemd."))
        } else if let problem = list?.problem {
            ContentUnavailableView {
                Label("Couldn't Read Units", systemImage: "gearshape.2")
            } description: {
                Text(user ? "User units aren't reachable over this connection. \(problem)" : problem)
            } actions: {
                Button("Try Again") { attempt += 1 }
                    .buttonStyle(.borderedProminent)
            }
        } else if let list {
            let shown = Systemd.filtered(list.units, kind: kind, state: state, search: search)
            let counts = SystemdCounts(list.units.filter { kind == nil || $0.kind == kind })
            if shown.isEmpty {
                if !search.isEmpty {
                    ContentUnavailableView.search(text: search)
                } else {
                    ContentUnavailableView("No Units", systemImage: "gearshape.2",
                                           description: Text(state == nil ? "Nothing of this kind here." : "No units match the filter."))
                }
            } else {
                List {
                    Section {
                        ForEach(shown) { unit in
                            NavigationLink {
                                UnitScreen(instance: instance, name: unit.name, user: user)
                            } label: {
                                UnitRow(unit: unit, showsKind: kind == nil)
                            }
                        }
                    } header: {
                        Text("\(counts.active) active · \(counts.failed) failed · \(counts.inactive) inactive · \(counts.masked) masked")
                    }
                }
            }
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func load() async {
        let client = SSHCommandClient(instance: instance, address: environment.sshAddress(for: instance))
        do {
            let output = try await client.run(Systemd.listCommand(user: user), limit: .seconds(15))
            if let parsed = Systemd.parse(output) {
                list = parsed
                unavailable = false
            } else {
                unavailable = true
            }
            error = nil
        } catch {
            self.error = SSHCommandClient.message(for: error, instance: instance)
        }
        await client.close()
    }
}

/// A unit's state as a dot: green active, red failed, orange masked, gray otherwise.
func unitColor(active: String, masked: Bool) -> Color {
    if masked { return .orange }
    switch active {
    case "active", "reloading", "activating": return .green
    case "failed": return .red
    default: return .gray
    }
}

private struct UnitRow: View {
    let unit: SystemdUnit
    let showsKind: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            StatusDot(unitColor(active: unit.active, masked: unit.isMasked))
            VStack(alignment: .leading, spacing: 2) {
                Text(showsKind ? unit.name : Self.shortName(unit.name))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if !unit.description.isEmpty {
                    Text(unit.description)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Text(unit.isMasked ? "masked" : unit.sub)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    /// Without the kind's suffix, which the picker already shows.
    static func shortName(_ name: String) -> String {
        guard let dot = name.lastIndex(of: ".") else { return name }
        return String(name[..<dot])
    }
}

/// One unit: its state, details, actions, Journal Logs and Unit File. Actions run with `sudo -n`;
/// when the server wants a password they open a terminal, like Upgrade All.
struct UnitScreen: View {
    let instance: ServiceInstance
    let name: String
    let user: Bool
    @Environment(AppEnvironment.self) private var environment
    @Environment(FeedbackCenter.self) private var feedback
    @State private var details: UnitDetails?
    @State private var error: String?
    @State private var attempt = 0
    @State private var running: UnitAction?
    @State private var asking: UnitAction?
    @State private var sudoAction: UnitAction?
    @State private var terminal: String?

    var body: some View {
        content
                            .confirmationDialog("\(asking?.title ?? "") \(UnitRow.shortName(name))?",
                                isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }),
                                titleVisibility: .visible, presenting: asking) { action in
                Button(action.title, role: .destructive) { Task { await run(action) } }
            } message: { action in
                Text(Self.warning(action))
            }
            .confirmationDialog("Run With Sudo?",
                                isPresented: Binding(get: { sudoAction != nil }, set: { if !$0 { sudoAction = nil } }),
                                titleVisibility: .visible, presenting: sudoAction) { action in
                Button("Open Terminal") { terminal = Systemd.terminalCommand(action, unit: name) }
            } message: { action in
                Text("\(instance.name) wants your password to \(action.rawValue) \(name). Foyer opens a terminal to run sudo. Type your password there.")
            }
            .navigationTitle(UnitRow.shortName(name))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let details {
                    let actions = Systemd.actions(for: details)
                    if let main = actions.first {
                        ToolbarItem(placement: .primaryAction) {
                            if running != nil {
                                ProgressView()
                            } else {
                                Button(main.title, systemImage: Self.icon(main)) { tapped(main) }
                            }
                        }
                    }
                    if actions.count > 1 {
                        ToolbarItem(placement: .primaryAction) {
                            MoreMenu {
                                ForEach(actions.dropFirst().filter { !$0.isDestructive }, id: \.self) { action in
                                    Button(action.title, systemImage: Self.icon(action)) { tapped(action) }
                                }
                                let destructive = actions.dropFirst().filter(\.isDestructive)
                                if !destructive.isEmpty {
                                    Divider()
                                    ForEach(destructive, id: \.self) { action in
                                        Button(action.title, systemImage: Self.icon(action), role: .destructive) { tapped(action) }
                                    }
                                }
                            }
                            .disabled(running != nil)
                        }
                    }
                }
            }
            .task(id: attempt) { await load() }
            .refreshable { await load() }
            .navigationDestination(item: $terminal) { command in
                SSHScreens.commandTerminal(instance: instance, command: command)
            }
            // Back from the sudo terminal: the state may have changed there.
            .onChange(of: terminal) { _, now in
                if now == nil { attempt += 1 }
            }
    }

    @ViewBuilder private var content: some View {
        if let error {
            ToolErrorView(title: "Couldn't Load Unit", message: error) {
                self.error = nil
                attempt += 1
            }
        } else if let details {
            List {
                Section {
                    HStack(spacing: 8) {
                        StatusDot(unitColor(active: details.active, masked: details.isMasked))
                        Text(details.isMasked ? "masked" : "\(details.active) (\(details.sub))")
                        Spacer()
                        if !details.fileState.isEmpty {
                            Text(details.fileState)
                                .font(.caption)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(.quaternary, in: Capsule())
                        }
                    }
                    if !details.description.isEmpty {
                        Text(details.description)
                            .foregroundStyle(.secondary)
                    }
                }
                Section("Details") {
                    if let pid = details.pid { LabeledContent("PID", value: "\(pid)") }
                    if let memory = details.memory {
                        LabeledContent("Memory", value: memory.formatted(.byteCount(style: .memory)))
                    }
                    if let started = details.started { LabeledContent("Started", value: started) }
                    if let path = details.path {
                        LabeledContent("Path") {
                            Text(path).font(.footnote.monospaced()).textSelection(.enabled)
                        }
                    }
                    ForEach(details.dropIns, id: \.self) { dropIn in
                        LabeledContent("Drop-in") {
                            Text(dropIn).font(.footnote.monospaced()).textSelection(.enabled)
                        }
                    }
                }
                Section {
                    NavigationLink {
                        JournalScreen(instance: instance, source: .unit(name, user: user), title: "Journal Logs")
                    } label: {
                        Label("Journal Logs", systemImage: "list.bullet.rectangle")
                    }
                    NavigationLink {
                        UnitFileScreen(instance: instance, name: name, user: user)
                    } label: {
                        Label("Unit File", systemImage: "doc.plaintext")
                    }
                }
            }
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    static func icon(_ action: UnitAction) -> String {
        switch action {
        case .start: "play.fill"
        case .stop: "stop.fill"
        case .restart: "arrow.clockwise"
        case .reload: "arrow.triangle.2.circlepath"
        case .enable: "checkmark.circle"
        case .disable: "circle.slash"
        case .mask: "eye.slash"
        case .unmask: "eye"
        }
    }

    static func warning(_ action: UnitAction) -> String {
        switch action {
        case .stop: "Whatever it runs stops until it's started again."
        case .disable: "It won't start by itself at boot."
        case .mask: "It can't be started at all, by hand or by anything else, until it's unmasked."
        default: ""
        }
    }

    private func tapped(_ action: UnitAction) {
        if action.isDestructive {
            asking = action
        } else {
            Task { await run(action) }
        }
    }

    private var address: @Sendable @MainActor () -> URL { environment.sshAddress(for: instance) }

    private func load() async {
        let client = SSHCommandClient(instance: instance, address: address)
        do {
            let output = try await client.run(Systemd.showCommand(unit: name, user: user))
            if let parsed = Systemd.parseShow(output) {
                details = parsed
                error = nil
            } else {
                error = "systemctl show printed nothing Foyer could read."
            }
        } catch {
            self.error = SSHCommandClient.message(for: error, instance: instance)
        }
        await client.close()
    }

    private func run(_ action: UnitAction) async {
        guard running == nil else { return }
        running = action
        let client = SSHCommandClient(instance: instance, address: address)
        do {
            let output = try await client.run(
                Systemd.actionCommand(action, unit: name, user: user, asRoot: SSHScreens.isRoot(instance)),
                limit: .seconds(60), dropOnError: false
            )
            switch Systemd.outcome(output) {
            case .done: feedback.succeed("\(action.title): \(UnitRow.shortName(name))")
            case .needsPassword: sudoAction = action
            case let .failed(message): feedback.fail(message.isEmpty ? "Couldn't \(action.rawValue) \(name)" : message)
            }
        } catch {
            feedback.fail(SSHCommandClient.message(for: error, instance: instance))
        }
        await client.close()
        running = nil
        await load()
    }
}

/// `systemctl cat`: the unit file and its drop-ins, read-only.
struct UnitFileScreen: View {
    let instance: ServiceInstance
    let name: String
    let user: Bool
    @Environment(AppEnvironment.self) private var environment
    @State private var text: String?
    @State private var error: String?
    @State private var attempt = 0

    var body: some View {
        Group {
            if let error {
                ToolErrorView(title: "Couldn't Load Unit File", message: error) {
                    self.error = nil
                    attempt += 1
                }
            } else if let text {
                ScrollView([.vertical, .horizontal]) {
                    Text(text)
                        .font(.footnote.monospaced())
                        .textSelection(.enabled)
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle("Unit File")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: attempt) {
            let client = SSHCommandClient(instance: instance, address: environment.sshAddress(for: instance))
            do {
                text = try await client.run(Systemd.catCommand(unit: name, user: user))
                error = nil
            } catch {
                self.error = SSHCommandClient.message(for: error, instance: instance)
            }
            await client.close()
        }
    }
}
