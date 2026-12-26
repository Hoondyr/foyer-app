import Core
import PortainerCore
import SharedUI
import SwiftUI

/// What a stack's deploy sheet is for.
enum StackDeploy: String, Identifiable {
    case redeploy, pullAndRedeploy
    var id: String { rawValue }
}

/// One stack: its settings, actions and containers.
struct StackScreen: View {
    let host: String?
    let client: any PortainerServicing
    let webBase: URL?
    let server: UUID?
    let onChange: @MainActor () async -> Void

    @Environment(FeedbackCenter.self) private var feedback
    @Environment(\.dismiss) private var dismiss
    @State private var model: StackModel
    @State private var pending: PendingAction?
    @State private var deploy: StackDeploy?
    @State private var confirmStop = false
    @State private var confirmDelete = false
    @State private var editing: StackEditorModel?

    init(env: Int, name: String, host: String?, client: any PortainerServicing, webBase: URL?, server: UUID? = nil, onChange: @escaping @MainActor () async -> Void) {
        self.host = host
        self.client = client
        self.webBase = webBase
        self.server = server
        self.onChange = onChange
        _model = State(initialValue: StackModel(env: env, name: name, client: client))
    }

    var body: some View {
        List {
            if let row = model.row {
                statusSection(row)
                if let stack = row.stack {
                    actionsSection(stack)
                }
                containersSection(row)
            }
        }
        .overlay {
            if model.row == nil {
                switch model.stacks {
                case .idle, .loading(previous: nil):
                    ProgressView()
                case let .failed(error, _):
                    ContentUnavailableView("Couldn't Load", systemImage: "exclamationmark.triangle", description: Text(error.userMessage))
                default:
                    ContentUnavailableView("Stack Not Found", systemImage: "square.stack.3d.up.slash")
                }
            }
        }
        .navigationTitle(model.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if model.stack != nil {
                ToolbarItem(placement: .primaryAction) {
                    MoreMenu {
                        Button("Delete", systemImage: "trash", role: .destructive) { confirmDelete = true }
                            .disabled(model.isWorking)
                    }
                    .confirmationDialog("Delete \(model.name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
                        Button("Delete", role: .destructive) {
                            Task {
                                let deleted = await feedback.run("Deleting \(model.name)", success: "Deleted \(model.name)") { () async throws(APIError) in
                                    try await model.delete()
                                }
                                await onChange()
                                if deleted { dismiss() }
                            }
                        }
                    } message: {
                        Text("Its containers are removed. Volumes are kept.")
                    }
                }
            }
        }
        .sheet(item: $deploy) { kind in
            if let stack = model.stack {
                StackDeploySheet(
                    title: kind == .redeploy ? "Redeploy \(stack.name)" : "Pull and Redeploy \(stack.name)",
                    actionTitle: kind == .redeploy ? "Redeploy" : "Pull and Redeploy",
                    options: StackDeployOptions(repull: false, prune: stack.prune)
                ) { options in
                    await act("Redeploying", "Redeployed") { () async throws(APIError) in
                        if kind == .redeploy {
                            try await model.redeploy(options: options)
                        } else {
                            try await model.pullAndRedeploy(options: options)
                        }
                    }
                    // Re-pulled images make the last update check stale.
                    if options.repull, let server { ImageUpdateCache.shared.markStale(server: server, env: model.env) }
                }
            }
        }
        .fullScreenCover(item: Binding(get: { editing.map(EditorItem.init) }, set: { if $0 == nil { editing = nil } })) { item in
            StackEditorScreen(model: item.model) { _ in
                await model.load()
                await onChange()
            }
        }
        .modifier(ContainerActionDialogs(pending: $pending) { container, pull in
            let recreated = await feedback.run("Recreating \(container.name)", success: "Recreated \(container.name)") { () async throws(APIError) in
                try await model.containers.recreate(container, pullImage: pull)
            }
            if recreated, let server { ImageUpdateCache.shared.markStale(server: server, env: model.env, dropping: [container.id]) }
        } rename: { container, name in
            await feedback.run("Renaming \(container.name)", success: "Renamed to \(name)") { () async throws(APIError) in
                try await model.containers.rename(container, to: name)
            }
        } remove: { container, volumes in
            await feedback.run("Removing \(container.name)", success: "Removed \(container.name)") { () async throws(APIError) in
                try await model.containers.remove(container, volumes: volumes)
            }
        })
        .task { await model.load() }
        .refreshable { await model.load() }
    }

    @ViewBuilder private func statusSection(_ row: StackRow) -> some View {
        Section {
            if let stack = row.stack {
                LabeledContent("Status") {
                    HStack(spacing: 6) {
                        StatusDot(stack.status == .active ? Color.green : .gray)
                        Text(stack.status == .active ? "Active" : stack.status == .inactive ? "Inactive" : "Unknown")
                    }
                }
                LabeledContent("Type", value: stack.isGit ? "Git" : "Compose")
                if let git = stack.git {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Repository")
                        Text(git.url).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    LabeledContent("Reference", value: git.reference.replacingOccurrences(of: "refs/heads/", with: ""))
                    if !git.path.isEmpty { LabeledContent("Compose File", value: git.path) }
                }
                if let created = stack.created {
                    LabeledContent("Created") { Text(created, format: .dateTime.day().month().year().hour().minute()) }
                }
                if let updated = stack.updated {
                    LabeledContent("Updated") { Text(updated, format: .relative(presentation: .named)) }
                }
            } else {
                LabeledContent("Type", value: "Limited")
            }
            LabeledContent("Containers", value: "\(row.running) of \(row.containers.count) running")
        } footer: {
            if row.isLimited {
                Text("Started outside Portainer. View only.")
            }
        }
    }

    @ViewBuilder private func actionsSection(_ stack: PortainerStack) -> some View {
        Section {
            if stack.status == .active {
                Button("Stop", systemImage: "stop.fill") { confirmStop = true }
                .confirmationDialog("Stop \(model.name)?", isPresented: $confirmStop, titleVisibility: .visible) {
                    Button("Stop", role: .destructive) {
                        Task { await act("Stopping", "Stopped") { () async throws(APIError) in try await model.stop() } }
                    }
                } message: {
                    Text("Every container in the stack stops.")
                }
            } else {
                Button("Start", systemImage: "play.fill") {
                    Task { await act("Starting", "Started") { () async throws(APIError) in try await model.start() } }
                }
            }
            if stack.isGit {
                Button("Pull and Redeploy", systemImage: "arrow.triangle.2.circlepath") { deploy = .pullAndRedeploy }
                    .disabled(stack.variablesUnreadable)
            } else {
                Button("Redeploy", systemImage: "arrow.triangle.2.circlepath") { deploy = .redeploy }
                    .disabled(stack.variablesUnreadable)
                Button("Edit Stack", systemImage: "pencil") {
                    Task { await edit() }
                }
                .disabled(model.file == nil || stack.variablesUnreadable)
            }
        } footer: {
            if stack.variablesUnreadable {
                Text("Portainer sent this stack's variables in a form Foyer can't read, so redeploying here could lose them. Use Portainer's web page.")
            }
        }
        // One action at a time: the buttons are off while one runs.
        .disabled(model.isWorking)
    }

    @ViewBuilder private func containersSection(_ row: StackRow) -> some View {
        if !row.containers.isEmpty {
            Section("Containers") {
                ForEach(row.containers) { container in
                    NavigationLink {
                        ContainerScreen(env: model.env, id: container.id, name: container.name, host: host, client: client, webBase: webBase, server: server) {
                            await model.load()
                        }
                    } label: {
                        ContainerRow(container: container, hasUpdate: ImageUpdateCache.shared.hasUpdate(server: server, env: model.env, container: container.id))
                    }
                    .contextMenu {
                        ContainerActionButtons(container: container) { action in
                            Task { await run(action, on: container) }
                        } ask: { pending = $0 }
                    }
                    .modifier(KillConfirmation(pending: $pending, container: container) { container in
                        await run(.kill, on: container)
                    })
                }
            }
        }
    }

    private func edit() async {
        do throws(APIError) {
            editing = try await model.editor()
        } catch {
            if error != .cancelled { feedback.fail(error) }
        }
    }

    private func act(_ working: String, _ done: String, _ action: () async throws(APIError) -> Void) async {
        await feedback.run("\(working) \(model.name)", success: "\(done) \(model.name)", action)
        await onChange()
    }

    private func run(_ action: ContainerAction, on container: DockerContainer) async {
        await feedback.run("\(action.working) \(container.name)", success: "\(action.done) \(container.name)") { () async throws(APIError) in
            try await model.containers.perform(action, on: container)
        }
        await model.load()
    }
}

/// Options for a deploy, then the action itself.
struct StackDeploySheet: View {
    let title: String
    let actionTitle: String
    @State var options: StackDeployOptions
    let deploy: @MainActor (StackDeployOptions) async -> Void
    @Environment(\.dismiss) private var dismiss

    init(title: String, actionTitle: String, options: StackDeployOptions, deploy: @escaping @MainActor (StackDeployOptions) async -> Void) {
        self.title = title
        self.actionTitle = actionTitle
        _options = State(initialValue: options)
        self.deploy = deploy
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Re-pull Images and Redeploy", isOn: $options.repull)
                    Toggle("Prune Services", isOn: $options.prune)
                } footer: {
                    Text("Re-pull fetches every image again even when the tag hasn't changed. Prune removes services the compose file no longer has.")
                }
                Section {
                    Button(actionTitle) {
                        let chosen = options
                        dismiss()
                        Task { await deploy(chosen) }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetCancelButton { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
