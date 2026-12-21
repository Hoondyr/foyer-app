import Core
import PortainerCore
import SharedUI
import SwiftUI
import TerminalUI

/// One container: state, live use, ports, settings, logs and actions.
struct ContainerScreen: View {
    let env: Int
    let name: String
    let host: String?
    let client: any PortainerServicing
    let webBase: URL?
    /// The Portainer server, for the last update check's result.
    let server: UUID?
    /// Called after an action so the list behind is fresh.
    let onChange: @MainActor () async -> Void

    @Environment(FeedbackCenter.self) private var feedback
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @State private var model: ContainerModel
    @State private var pending: PendingAction?

    init(env: Int, id: String, name: String, host: String?, client: any PortainerServicing, webBase: URL?, server: UUID? = nil, onChange: @escaping @MainActor () async -> Void) {
        self.env = env
        self.name = name
        self.host = host
        self.client = client
        self.webBase = webBase
        self.server = server
        self.onChange = onChange
        _model = State(initialValue: ContainerModel(env: env, id: id, client: client))
    }

    var body: some View {
        LoadableView(model.details, isEmpty: { _ in false }, emptyTitle: "No Container") {
            await model.load()
        } content: { details in
            List {
                statusSection(details)
                usageSection
                if !details.ports.isEmpty { portsSection(details) }
                Section {
                    NavigationLink {
                        LogsScreen(env: env, id: model.id, name: details.name, client: client)
                    } label: {
                        Label("Logs", systemImage: "text.alignleft")
                    }
                    if details.state == .running {
                        NavigationLink {
                            TerminalLauncher(transport: ConsoleTransport(client: client, env: env, container: model.id, name: details.name))
                        } label: {
                            Label("Console", systemImage: "terminal")
                        }
                    }
                }
                if !details.environment.isEmpty {
                    Section("Environment Variables") {
                        ForEach(Array(details.environment.enumerated()), id: \.offset) { _, variable in
                            KeyValueRow(name: variable.name, value: variable.value)
                        }
                    }
                }
                if !details.mounts.isEmpty {
                    Section("Mounts") {
                        ForEach(details.mounts, id: \.self) { mount in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(mount.destination).font(.body.monospaced())
                                Text("\(mount.type == "volume" ? "Volume" : "Host path") \(mount.source)\(mount.readOnly ? " · read only" : "")")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            .textSelection(.enabled)
                        }
                    }
                }
                if !details.networks.isEmpty {
                    Section("Networks") {
                        ForEach(details.networks, id: \.self) { network in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(network.name)
                                Text([network.ipAddress, network.gateway.map { "gateway \($0)" }, network.macAddress].compactMap(\.self).joined(separator: " · "))
                                    .font(.footnote.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            .textSelection(.enabled)
                        }
                    }
                }
                if !details.labels.isEmpty {
                    Section("Labels") {
                        ForEach(details.labels, id: \.self) { label in
                            KeyValueRow(name: label.name, value: label.value)
                        }
                    }
                }
            }
        }
        .navigationTitle(model.details.value?.name ?? name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                MoreMenu {
                    if let container = currentContainer {
                        ContainerActionButtons(container: container) { action in
                            Task { await run(action) }
                        } ask: { pending = $0 }
                    }
                    if let page = webPage {
                        Divider()
                        Button("Open in Portainer", systemImage: "safari") { openURL(page) }
                    }
                }
                .modifier(KillConfirmation(pending: $pending, container: nil) { _ in await run(.kill) })
            }
        }
        .modifier(ContainerActionDialogs(pending: $pending) { container, pull in
            let recreated = await feedback.run("Recreating \(container.name)", success: "Recreated \(container.name)") { () async throws(APIError) in
                try await model.recreate(pullImage: pull)
            }
            if recreated, let server { ImageUpdateCache.shared.markStale(server: server, env: env, dropping: [container.id]) }
            await onChange()
        } rename: { container, newName in
            await feedback.run("Renaming \(container.name)", success: "Renamed to \(newName)") { () async throws(APIError) in
                try await model.rename(to: newName)
            }
            await onChange()
        } remove: { container, volumes in
            let removed = await feedback.run("Removing \(container.name)", success: "Removed \(container.name)") { () async throws(APIError) in
                try await model.remove(volumes: volumes)
            }
            await onChange()
            if removed { dismiss() }
        })
        .task { await model.load() }
        .task {
            // Live use while the screen is open; stops when it closes.
            while !Task.isCancelled {
                await model.refreshStats()
                try? await Task.sleep(for: .seconds(5))
            }
        }
        .refreshable { await model.load() }
    }

    /// The loaded container as a list row value, for the shared action buttons.
    private var currentContainer: DockerContainer? {
        guard let details = model.details.value else { return nil }
        return DockerContainer(id: model.id, name: details.name, image: details.image, state: details.state, stack: details.stack)
    }

    private var webPage: URL? {
        guard let webBase else { return nil }
        return WebLink(title: "Portainer", path: "#!/\(env)/docker/containers/\(model.id)", systemImage: "safari").url(base: webBase)
    }

    private func run(_ action: ContainerAction) async {
        await feedback.run("\(action.working) \(model.details.value?.name ?? name)", success: "\(action.done) \(model.details.value?.name ?? name)") { () async throws(APIError) in
            try await model.perform(action)
        }
        await onChange()
    }

    @ViewBuilder private func statusSection(_ details: ContainerDetails) -> some View {
        Section {
            LabeledContent("State") {
                HStack(spacing: 6) {
                    StatusDot(details.state.tint)
                    Text(stateText(details))
                }
            }
            if let health = details.health {
                LabeledContent("Health") {
                    HStack(spacing: 6) {
                        Image(systemName: health == .unhealthy ? "xmark.circle.fill" : "checkmark.circle")
                        Text(health.rawValue.capitalized)
                    }
                    .foregroundStyle(health == .unhealthy ? .red : .secondary)
                }
                .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("Image")
                Text(details.image)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if ImageUpdateCache.shared.hasUpdate(server: server, env: env, container: model.id) {
                updateRow(details)
            }
            if let stack = details.stack { LabeledContent("Stack", value: stack) }
            if let started = details.startedAt, details.state.isRunning {
                LabeledContent("Started") { Text(started, format: .relative(presentation: .named)) }
            } else if let finished = details.finishedAt {
                LabeledContent("Stopped") { Text(finished, format: .relative(presentation: .named)) }
            }
            if let created = details.created {
                LabeledContent("Created") { Text(created, format: .dateTime.day().month().year().hour().minute()) }
            }
            LabeledContent("Restart Policy", value: details.restartPolicy ?? "no")
            if details.restartCount > 0 { LabeledContent("Restarts", value: "\(details.restartCount)") }
            if let command = details.command, !command.isEmpty {
                LabeledContent("Command") { Text(command).font(.footnote.monospaced()).textSelection(.enabled) }
            }
        }
    }

    /// "Update available", opening where to see what changed when there's a link.
    @ViewBuilder private func updateRow(_ details: ContainerDetails) -> some View {
        let labels = Dictionary(details.labels.map { ($0.name, $0.value) }, uniquingKeysWith: { a, _ in a })
        if let link = UpdateLink.url(image: details.image, labels: labels) {
            Button { openURL(link) } label: {
                HStack {
                    Label("Update available", systemImage: "arrow.up.circle.fill")
                    Spacer()
                    Text("See What's New").foregroundStyle(.secondary)
                }
            }
        } else {
            Label("Update available", systemImage: "arrow.up.circle.fill").foregroundStyle(.blue)
        }
    }

    private func stateText(_ details: ContainerDetails) -> String {
        if details.state == .exited, let code = details.exitCode { return "Exited (\(code))" }
        return details.state.title
    }

    @ViewBuilder private var usageSection: some View {
        if let stats = model.stats, model.details.value?.state == .running {
            Section("Usage") {
                if let cpu = stats.cpuPercent { LabeledContent("CPU", value: PortainerFormat.percent(cpu)) }
                if let used = stats.memoryUsed {
                    LabeledContent("Memory", value: stats.memoryLimit.map { "\(PortainerFormat.bytes(used)) of \(PortainerFormat.bytes($0))" } ?? PortainerFormat.bytes(used))
                }
                if let rates = model.rates {
                    LabeledContent("Network", value: "↓ \(PortainerFormat.speed(rates.received)) · ↑ \(PortainerFormat.speed(rates.sent))")
                }
            }
        }
    }

    @ViewBuilder private func portsSection(_ details: ContainerDetails) -> some View {
        Section {
            ForEach(details.ports, id: \.self) { port in
                if let url = portURL(port) {
                    Button { openURL(url) } label: {
                        HStack {
                            Text(port.title).font(.body.monospaced())
                            Spacer()
                            Image(systemName: "safari").foregroundStyle(.secondary)
                        }
                    }
                } else {
                    Text(port.title).font(.body.monospaced())
                }
            }
        } header: {
            Text("Ports")
        }
    }

    /// Published TCP ports open in Safari at the machine's address.
    private func portURL(_ port: PortMapping) -> URL? {
        guard port.type == "tcp", let published = port.publicPort, let address = host ?? webBase?.host() else { return nil }
        let scheme = [443, 8443, 9443].contains(published) ? "https" : "http"
        return URL(string: "\(scheme)://\(address):\(published)")
    }
}

/// A name above its value, both selectable.
struct KeyValueRow: View {
    let name: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.footnote).foregroundStyle(.secondary)
            Text(value.isEmpty ? " " : value).font(.body.monospaced())
        }
        .textSelection(.enabled)
    }
}
