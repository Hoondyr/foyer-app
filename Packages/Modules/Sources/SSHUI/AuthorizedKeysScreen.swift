import Core
import SSHCore
import SharedUI
import SwiftUI
import UIKit

/// The server's `~/.ssh/authorized_keys`. Foyer's own keys are marked, `plus`
/// adds one that isn't there yet, and long-press removes a key (never the one this host signs
/// in with, so Foyer can't lock itself out).
struct AuthorizedKeysScreen: View {
    let instance: ServiceInstance
    @Environment(AppEnvironment.self) private var environment
    @Environment(FeedbackCenter.self) private var feedback
    @State private var keys: [AuthorizedKey]?
    @State private var error: String?
    @State private var attempt = 0
    @State private var removing: AuthorizedKey?
    @State private var pasting = false

    private var store: SSHKeyStore { SSHKeyStore(secrets: KeychainStore()) }

    /// Foyer's keys by their base64 blob.
    private var foyerKeys: [String: SSHKeyRecord] {
        Dictionary(store.keys().compactMap { record in AuthorizedKeys.blob(ofPublicKey: record.publicKey).map { ($0, record) } },
                   uniquingKeysWith: { first, _ in first })
    }

    /// The key this host signs in with, as picked in its server form.
    private var signInBlob: String? {
        guard let saved = try? KeychainStore().secret(for: instance.id.uuidString), let id = UUID(uuidString: saved),
              let record = store.keys().first(where: { $0.id == id }) else { return nil }
        return AuthorizedKeys.blob(ofPublicKey: record.publicKey)
    }

    var body: some View {
        content
            .navigationTitle("Authorized Keys")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let keys {
                    let installed = Set(keys.map(\.blob))
                    let missing = store.keys().filter { record in
                        AuthorizedKeys.blob(ofPublicKey: record.publicKey).map { !installed.contains($0) } ?? false
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Menu("Add Key", systemImage: "plus") {
                            Button("Paste a Public Key", systemImage: "doc.on.clipboard") { pasting = true }
                            if !missing.isEmpty {
                                Section("Add a Foyer Key") {
                                    ForEach(missing) { record in
                                        Button(record.name, systemImage: "key") { Task { await add(record) } }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .task(id: attempt) { await load() }
            .refreshable { await load() }
            .sheet(isPresented: $pasting) {
                PasteKeySheet(installed: Set(keys?.map(\.blob) ?? [])) { line in
                    await install(line)
                }
            }
    }

    @ViewBuilder private var content: some View {
        if let error {
            ToolErrorView(title: "Couldn't Load Keys", message: error) {
                self.error = nil
                attempt += 1
            }
        } else if let keys {
            if keys.isEmpty {
                ContentUnavailableView("No Authorized Keys", systemImage: "key",
                                       description: Text("~/.ssh/authorized_keys on \(instance.name) has no keys."))
            } else {
                let foyer = foyerKeys
                let signIn = signInBlob
                List(keys) { key in
                    let isSignIn = key.blob == signIn
                    AuthorizedKeyRow(key: key, foyerName: foyer[key.blob]?.name, isSignIn: isSignIn)
                        .contextMenu {
                            Button("Copy Fingerprint", systemImage: "doc.on.doc") {
                                UIPasteboard.general.string = key.fingerprint
                                feedback.succeed("Fingerprint copied")
                            }
                            if !isSignIn {
                                Divider()
                                Button("Remove", systemImage: "trash", role: .destructive) { removing = key }
                            }
                        }
                        .confirmation("Remove This Key?", for: key, pending: $removing) { pending in
                            Button("Remove", role: .destructive) { Task { await remove(pending) } }
                        } message: { pending in
                            Text("\(pending.comment.isEmpty ? pending.fingerprint : pending.comment) can no longer sign in to \(instance.name).")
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
            keys = AuthorizedKeys.parse(try await client.run(AuthorizedKeys.listCommand))
            error = nil
        } catch {
            self.error = SSHCommandClient.message(for: error, instance: instance)
        }
        await client.close()
    }

    /// Runs a command that ends with `@@exit <status>`, then reads the file again.
    private func change(_ command: String, done: String, failed: String) async {
        let client = SSHCommandClient(instance: instance, address: address)
        do {
            let output = try await client.run(command, dropOnError: false)
            let lines = output.split(whereSeparator: \.isNewline).map(String.init)
            if lines.last == "@@exit 0" {
                feedback.succeed(done)
            } else {
                let message = lines.filter { !$0.hasPrefix("@@exit") }.joined(separator: " ")
                feedback.fail(message.isEmpty ? failed : message)
            }
        } catch {
            feedback.fail(SSHCommandClient.message(for: error, instance: instance))
        }
        await client.close()
        await load()
    }

    private func add(_ record: SSHKeyRecord) async {
        await change(InstallCommand.make(publicKey: record.publicKey) + " 2>&1; echo \"@@exit $?\"",
                     done: "Added \(record.name)", failed: "Couldn't add \(record.name)")
    }

    /// Adds a pasted key line. Returns an error to show in the sheet, or nil when it was added.
    private func install(_ line: String) async -> String? {
        let client = SSHCommandClient(instance: instance, address: address)
        defer { Task { await client.close() } }
        do {
            let output = try await client.run(InstallCommand.make(publicKey: line) + " 2>&1; echo \"@@exit $?\"", dropOnError: false)
            let lines = output.split(whereSeparator: \.isNewline).map(String.init)
            guard lines.last == "@@exit 0" else {
                let message = lines.filter { !$0.hasPrefix("@@exit") }.joined(separator: " ")
                return message.isEmpty ? "Couldn't add the key" : message
            }
            feedback.succeed("Key added")
            await load()
            return nil
        } catch {
            return SSHCommandClient.message(for: error, instance: instance)
        }
    }

    private func remove(_ key: AuthorizedKey) async {
        // Checked again here: the sign-in key is never removed, even if the menu was stale.
        guard key.blob != signInBlob else { return }
        await change(AuthorizedKeys.removeCommand(blob: key.blob), done: "Key removed", failed: "Couldn't remove the key")
    }
}

private struct AuthorizedKeyRow: View {
    let key: AuthorizedKey
    let foyerName: String?
    let isSignIn: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(key.comment.isEmpty ? "No name" : key.comment)
                    .foregroundStyle(key.comment.isEmpty ? .secondary : .primary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(Self.typeName(key.type))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(key.fingerprint)
                .font(.footnote.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            if let foyerName {
                Label(isSignIn ? "Foyer: \(foyerName) · Signed in with" : "Foyer: \(foyerName)", systemImage: "key.fill")
                    .font(.caption)
                    .foregroundStyle(.tint)
            }
        }
        .accessibilityElement(children: .combine)
    }

    static func typeName(_ type: String) -> String {
        switch type {
        case "ssh-ed25519": "Ed25519"
        case "ssh-rsa": "RSA"
        case "ssh-dss": "DSA"
        case let other where other.hasPrefix("ecdsa"): "ECDSA"
        case let other where other.hasPrefix("sk-"): "Security Key"
        default: type
        }
    }
}

/// Paste any public key to add to the server, not only Foyer's own.
private struct PasteKeySheet: View {
    let installed: Set<String>
    let add: @MainActor (String) async -> String?
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var name = ""
    @State private var saving = false
    @State private var failure: String?
    @State private var confirmCancel = false

    private var line: String? { AuthorizedKeys.line(fromPasted: text, name: name) }
    private var isInstalled: Bool { line.flatMap(AuthorizedKeys.blob(ofPublicKey:)).map(installed.contains) ?? false }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("ssh-ed25519 AAAA… name", text: $text, axis: .vertical)
                        .font(.footnote.monospaced())
                        .lineLimit(3...8)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Button("Paste", systemImage: "doc.on.clipboard") {
                        text = UIPasteboard.general.string ?? text
                    }
                } header: {
                    Text("Public Key")
                } footer: {
                    if !text.isEmpty, line == nil {
                        Text("This isn't a public key Foyer can read. It starts with ssh-ed25519, ssh-rsa, ecdsa-… or sk-….")
                    } else if isInstalled {
                        Text("This key is already on the server.")
                    }
                }
                Section {
                    TextField("Name (optional)", text: $name)
                        .autocorrectionDisabled()
                } footer: {
                    Text("Saved as the key's comment. Left empty, the pasted comment is kept.")
                }
                if let failure {
                    Section {
                        Label(failure, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Paste a Public Key")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(!text.isEmpty || !name.isEmpty || saving)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetCancelButton {
                        if text.isEmpty && name.isEmpty { dismiss() } else { confirmCancel = true }
                    }
                    .disabled(saving)
                    .confirmationDialog("Discard your changes?", isPresented: $confirmCancel, titleVisibility: .visible) {
                        Button("Discard Changes", role: .destructive) { dismiss() }
                        Button("Keep Editing", role: .cancel) {}
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if saving {
                        ProgressView()
                    } else {
                        Button("Add") {
                            guard let line, !saving else { return }
                            saving = true
                            Task {
                                failure = await add(line)
                                saving = false
                                if failure == nil { dismiss() }
                            }
                        }
                        .disabled(line == nil || isInstalled)
                    }
                }
            }
        }
    }
}
