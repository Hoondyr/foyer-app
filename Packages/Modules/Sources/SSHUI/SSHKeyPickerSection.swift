import Core
import SSHCore
import SharedUI
import SwiftUI
import UIKit

/// The server form's key section: a key from the SSH Keys list, and Copy Install Command.
struct SSHKeyPickerSection: View {
    @Binding var selection: String
    @State private var keys: [SSHKeyRecord] = []
    @Environment(FeedbackCenter.self) private var feedback

    private var store: SSHKeyStore { SSHKeyStore(secrets: KeychainStore()) }
    private var picked: SSHKeyRecord? { keys.first { $0.id.uuidString == selection } }

    var body: some View {
        Section {
            if keys.isEmpty {
                NavigationLink {
                    SSHKeysScreen()
                } label: {
                    Label("Add a Key", systemImage: "key")
                }
            } else {
                Picker("Key", selection: $selection) {
                    if picked == nil { Text("Choose").tag(selection) }
                    ForEach(keys) { key in
                        Text(key.name).tag(key.id.uuidString)
                    }
                }
            }
            if let picked {
                Button("Copy Install Command", systemImage: "doc.on.doc") {
                    UIPasteboard.general.string = InstallCommand.pasteable(publicKey: picked.publicKey)
                    feedback.succeed("Install command copied")
                }
            }
        } footer: {
            if keys.isEmpty {
                Text("No SSH keys yet. Keys live in Settings → SSH Keys and can be shared by hosts.")
            } else {
                Text("Paste the install command into the server once, and this key signs in from then on.")
            }
        }
        .onAppear {
            keys = store.keys().sorted { $0.created < $1.created }
            if picked == nil, selection.isEmpty, keys.count == 1 { selection = keys[0].id.uuidString }
        }
    }
}
