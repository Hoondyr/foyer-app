import Core
import PortainerCore
import SharedUI
import SwiftUI

/// Which containers have a newer image on their registry, with a link to see what changed
/// and Recreate with Latest Image. Private registries need a sign-in (Registry Sign-ins).
struct UpdatesScreen: View {
    let server: UUID

    @Environment(FeedbackCenter.self) private var feedback
    @Environment(\.openURL) private var openURL
    @State private var model: UpdatesModel
    @State private var recreating: UpdateRow?
    @State private var signIns = false

    init(server: UUID, env: Int, client: any PortainerServicing) {
        self.server = server
        let store = RegistryCredentialStore(secrets: KeychainStore(), server: server)
        _model = State(initialValue: UpdatesModel(server: server, env: env, client: client, credentials: { store.load() }))
    }

    var body: some View {
        LoadableView(model.state, isEmpty: { $0.isEmpty }, emptyTitle: "No Containers", emptySystemImage: "shippingbox") {
            await model.check(force: true)
        } content: { rows in
            List {
                Section {
                    ForEach(rows) { row in
                        UpdateRowView(row: row) {
                            if let link = row.link { openURL(link) }
                        } recreate: {
                            recreating = row
                        }
                        .confirmationDialog(
                            "Recreate \(row.container.name) with the latest image?",
                            isPresented: Binding(get: { recreating?.id == row.id }, set: { if !$0, recreating?.id == row.id { recreating = nil } }),
                            titleVisibility: .visible
                        ) {
                            Button("Recreate with Latest Image") {
                                Task {
                                    await feedback.run("Updating \(row.container.name)", success: "Updated \(row.container.name)") { () async throws(APIError) in
                                        try await model.recreate(row)
                                    }
                                }
                            }
                        } message: {
                            Text("Pulls \(row.container.image) and recreates the container with the same settings. It stops for a moment while that happens.")
                        }
                    }
                } header: {
                    Text(model.updateCount == 0 ? "All up to date" : model.updateCount == 1 ? "1 update" : "\(model.updateCount) updates")
                } footer: {
                    if let checked = model.checked {
                        Text("Checked \(checked.formatted(.relative(presentation: .named))). Private images need a sign-in (the key button).")
                    }
                }
            }
        }
        .navigationTitle("Updates")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Check Again", systemImage: "arrow.clockwise") {
                    Task { await model.check(force: true) }
                }
                .disabled({ if case .loading = model.state { true } else { false } }())
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Registry Sign-ins", systemImage: "key") { signIns = true }
            }
        }
        .sheet(isPresented: $signIns, onDismiss: { Task { await model.check(force: true) } }) {
            RegistrySignInsScreen(store: RegistryCredentialStore(secrets: KeychainStore(), server: server))
        }
        .task { await model.check() }
        .refreshable { await model.check(force: true) }
    }
}

/// A container, its image and update status. An update gets two round buttons: see what's
/// new and recreate; long-press for the same with their full names.
struct UpdateRowView: View {
    let row: UpdateRow
    let seeWhatsNew: () -> Void
    let recreate: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.container.name)
                Text(row.container.image)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                UpdateStatusLabel(status: row.status)
            }
            Spacer(minLength: 4)
            if row.status == .updateAvailable {
                if row.link != nil {
                    Button("See What's New", systemImage: "safari", action: seeWhatsNew)
                        .rowIconButton()
                }
                Button("Recreate with Latest Image", systemImage: "arrow.down.circle", action: recreate)
                    .rowIconButton()
            }
        }
        .contextMenu {
            if row.status == .updateAvailable {
                if row.link != nil {
                    Button("See What's New", systemImage: "safari", action: seeWhatsNew)
                }
                Button("Recreate with Latest Image", systemImage: "arrow.down.circle", action: recreate)
            }
        }
    }
}

/// The status as a short label; anything that went wrong shows an X.
struct UpdateStatusLabel: View {
    let status: ImageUpdateStatus

    var body: some View {
        Label(title, systemImage: image)
            .font(.caption)
            .foregroundStyle(tint)
            .labelStyle(.titleAndIcon)
    }

    private var title: String {
        switch status {
        case .updateAvailable: "Update available"
        case .upToDate: "Up to date"
        case .builtLocally: "Built locally"
        case .couldNotCheck: "Couldn't check"
        }
    }

    private var image: String {
        switch status {
        case .updateAvailable: "arrow.up.circle.fill"
        case .upToDate: "checkmark.circle"
        case .builtLocally: "hammer"
        case .couldNotCheck: "xmark.circle"
        }
    }

    private var tint: Color {
        switch status {
        case .updateAvailable: .blue
        case .couldNotCheck: .red
        case .upToDate, .builtLocally: .secondary
        }
    }
}

/// Sign-ins for private registries, kept in the Keychain and used only to check for updates.
struct RegistrySignInsScreen: View {
    let store: RegistryCredentialStore
    @Environment(\.dismiss) private var dismiss
    @State private var credentials: [RegistryCredential] = []
    @State private var host = ""
    @State private var username = ""
    @State private var token = ""
    @State private var removing: RegistryCredential?
    @State private var saveError: String?

    private var draft: RegistryCredential { RegistryCredential(host: host, username: username, token: token) }
    private var canAdd: Bool { !draft.host.isEmpty && !draft.username.isEmpty && !draft.token.isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                if !credentials.isEmpty {
                    Section("Signed In") {
                        ForEach(credentials) { credential in
                            LabeledContent(credential.host, value: credential.username)
                                .contextMenu {
                                    Button("Remove", systemImage: "trash", role: .destructive) { removing = credential }
                                }
                                .confirmationDialog(
                                    "Remove the sign-in for \(credential.host)?",
                                    isPresented: Binding(get: { removing == credential }, set: { if !$0, removing == credential { removing = nil } }),
                                    titleVisibility: .visible
                                ) {
                                    Button("Remove", role: .destructive) {
                                        save(credentials.filter { $0 != credential })
                                    }
                                }
                        }
                    }
                }
                Section {
                    TextField("Registry, such as ghcr.io", text: $host)
                        .keyboardType(.URL)
                    TextField("Username", text: $username)
                    SecureField("Token", text: $token)
                    Button("Add Sign-in", systemImage: "plus") {
                        save(credentials.filter { $0.host != draft.host } + [draft])
                        host = ""
                        username = ""
                        token = ""
                    }
                    .disabled(!canAdd)
                } header: {
                    Text("Add")
                } footer: {
                    Text("For GitHub (ghcr.io), use a token that can read packages. Docker Hub is docker.io. Sign-ins stay on this phone and are only used to check for updates.")
                }
                if let saveError {
                    Section {
                        Label(saveError, systemImage: "xmark.circle").foregroundStyle(.red)
                    }
                }
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .navigationTitle("Registry Sign-ins")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear { credentials = store.load() }
        }
    }

    private func save(_ new: [RegistryCredential]) {
        do {
            try store.save(new)
            credentials = new
            saveError = nil
        } catch {
            saveError = "Couldn't save to the Keychain."
        }
    }
}
