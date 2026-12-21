import Core
import SSHCore
import SharedUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Settings → SSH Keys: the shared list of keys hosts sign in with.
struct SSHKeysScreen: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(FeedbackCenter.self) private var feedback
    @State private var keys: [SSHKeyRecord] = []
    @State private var sheet: Sheet?
    @State private var pendingDelete: SSHKeyRecord?

    enum Sheet: String, Identifiable {
        case generate, add
        var id: String { rawValue }
    }

    private var store: SSHKeyStore { SSHKeyStore(secrets: KeychainStore()) }

    var body: some View {
        List {
            if keys.isEmpty {
                ContentUnavailableView(
                    "No SSH Keys", systemImage: "key",
                    description: Text("Generate a key here, then paste its install command into your server once.")
                )
            }
            ForEach(keys) { key in
                SSHKeyRow(key: key, hosts: hosts(using: key))
                    .contextMenu {
                        Button("Copy Public Key", systemImage: "doc.on.doc") { copy(key.publicKey, "Public key copied") }
                        Button("Copy Install Command", systemImage: "doc.on.doc") {
                            copy(InstallCommand.pasteable(publicKey: key.publicKey), "Install command copied")
                        }
                        Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = key }
                    }
                    .confirmationDialog(
                        "Delete \(key.name)?", isPresented: Binding(get: { pendingDelete == key }, set: { if !$0 { pendingDelete = nil } }),
                        titleVisibility: .visible
                    ) {
                        Button("Delete", role: .destructive) { delete(key) }
                    } message: {
                        let hosts = hosts(using: key)
                        Text(hosts.isEmpty ? "No hosts use this key." : "Used by \(hosts.joined(separator: ", ")). They can't sign in until they get another key.")
                    }
            }
        }
        .navigationTitle("SSH Keys")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu("Add Key", systemImage: "plus") {
                    Button("Generate Key", systemImage: "wand.and.stars") { sheet = .generate }
                    Button("Import Key", systemImage: "square.and.arrow.down") { sheet = .add }
                }
            }
        }
        .sheet(item: $sheet, onDismiss: reload) { sheet in
            switch sheet {
            case .generate: GenerateKeySheet(store: store)
            case .add: ImportKeySheet(store: store)
            }
        }
        .onAppear(perform: reload)
    }

    private func reload() { keys = store.keys().sorted { $0.created < $1.created } }

    /// Names of the SSH servers that sign in with this key.
    private func hosts(using key: SSHKeyRecord) -> [String] {
        environment.instances.instances(ofKind: SSHModule.kind.id)
            .filter { (try? environment.instances.apiKey(for: $0.id)) == key.id.uuidString }
            .map(\.name)
    }

    private func copy(_ text: String, _ message: String) {
        UIPasteboard.general.string = text
        feedback.succeed(message)
    }

    private func delete(_ key: SSHKeyRecord) {
        do {
            try store.remove(key.id)
            feedback.succeed("Deleted \(key.name)")
        } catch {
            feedback.fail("Couldn't delete \(key.name)")
        }
        reload()
    }
}

struct SSHKeyRow: View {
    let key: SSHKeyRecord
    let hosts: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(key.name)
            Text([key.kind.displayName, key.created.formatted(date: .abbreviated, time: .omitted), hosts.isEmpty ? nil : hosts.joined(separator: ", ")]
                .compactMap(\.self).joined(separator: " · "))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}

/// The public key of a key just made, with the two copy buttons.
struct PublicKeySection: View {
    let publicKey: String
    @Environment(FeedbackCenter.self) private var feedback

    var body: some View {
        Section {
            Text(publicKey)
                .font(.caption.monospaced())
                .textSelection(.enabled)
            Button("Copy Public Key", systemImage: "doc.on.doc") {
                UIPasteboard.general.string = publicKey
                feedback.succeed("Public key copied")
            }
            Button("Copy Install Command", systemImage: "doc.on.doc") {
                UIPasteboard.general.string = InstallCommand.pasteable(publicKey: publicKey)
                feedback.succeed("Install command copied")
            }
        } header: {
            Text("Public Key")
        } footer: {
            Text("Paste the install command into the server once. It adds this key to ~/.ssh/authorized_keys.")
        }
    }
}

struct GenerateKeySheet: View {
    let store: SSHKeyStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = "Foyer"
    @State private var made: SSHKeyRecord?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                if let made {
                    Section { LabeledContent("Name", value: made.name) }
                    PublicKeySection(publicKey: made.publicKey)
                } else {
                    Section {
                        TextField("Name", text: $name)
                    } footer: {
                        Text("An Ed25519 key, kept in the Keychain on this phone.")
                    }
                    if let error {
                        Label(error, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Generate Key")
            .navigationBarTitleDisplayMode(.inline)
            .feedbackBanner()
            .toolbar {
                if made == nil {
                    ToolbarItem(placement: .cancellationAction) { SheetCancelButton { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Generate", action: generate)
                            .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                } else {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
            }
        }
    }

    private func generate() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let key = SSHKeyCrypto.generateEd25519(comment: "foyer")
        let record = SSHKeyRecord(name: trimmed, kind: .ed25519, publicKey: key.publicKey)
        do {
            try store.add(record, privateKey: key.pem, passphrase: nil)
            made = record
        } catch {
            self.error = "The key couldn't be saved to the Keychain"
        }
    }
}

struct ImportKeySheet: View {
    let store: SSHKeyStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var pem = ""
    @State private var passphrase = ""
    @State private var error: String?
    @State private var importing = false
    @State private var added: SSHKeyRecord?

    var body: some View {
        NavigationStack {
            Form {
                if let added {
                    Section {
                        LabeledContent("Name", value: added.name)
                    } footer: {
                        if added.kind == .rsa {
                            Text("Newer servers may refuse RSA sign-ins from Foyer. If this one does, generate an Ed25519 key.")
                        }
                    }
                    PublicKeySection(publicKey: added.publicKey)
                } else {
                    Section {
                        TextField("Name", text: $name)
                        SecureField("Passphrase (optional)", text: $passphrase)
                    }
                    Section {
                        TextEditor(text: $pem)
                            .font(.caption.monospaced())
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .frame(minHeight: 160)
                        Button("Choose File", systemImage: "folder") { importing = true }
                    } header: {
                        Text("Private Key")
                    } footer: {
                        Text("Paste an OpenSSH private key (Ed25519 or RSA), or choose the file, such as id_ed25519.")
                    }
                    if let error {
                        Label(error, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Import Key")
            .navigationBarTitleDisplayMode(.inline)
            .feedbackBanner()
            .toolbar {
                if added == nil {
                    ToolbarItem(placement: .cancellationAction) { SheetCancelButton { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Import", action: add)
                            .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || pem.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                } else {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.data, .text, .item]) { result in
                guard case let .success(url) = result else { return }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                if let text = try? String(contentsOf: url, encoding: .utf8) {
                    pem = text
                    if name.isEmpty { name = url.lastPathComponent }
                } else {
                    error = "That file couldn't be read"
                }
            }
            .onChange(of: pem) { error = nil }
            .onChange(of: passphrase) { error = nil }
        }
    }

    private func add() {
        let trimmedName = name.trimmingCharacters(in: .whitespaces)
        do throws(SSHKeyCrypto.KeyError) {
            let read = try SSHKeyCrypto.read(pem: pem, passphrase: passphrase, comment: "")
            let record = SSHKeyRecord(name: trimmedName, kind: read.kind, publicKey: read.publicKey)
            do {
                try store.add(record, privateKey: pem.trimmingCharacters(in: .whitespacesAndNewlines) + "\n", passphrase: passphrase)
                added = record
            } catch {
                self.error = "The key couldn't be saved to the Keychain"
            }
        } catch {
            self.error = error.message
        }
    }
}
