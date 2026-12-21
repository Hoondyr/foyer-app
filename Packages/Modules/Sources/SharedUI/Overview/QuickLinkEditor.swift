import Core
import SwiftUI

/// Adds or edits a quick link: its address and an optional name.
struct QuickLinkEditor: View {
    enum Mode: Identifiable {
        case add
        case edit(QuickLink)
        var id: String {
            switch self {
            case .add: "add"
            case let .edit(link): link.id.uuidString
            }
        }
    }

    let mode: Mode
    let onSave: (QuickLink) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var name = ""

    init(mode: Mode, onSave: @escaping (QuickLink) -> Void) {
        self.mode = mode
        self.onSave = onSave
        if case let .edit(link) = mode {
            _address = State(initialValue: link.url.absoluteString)
            _name = State(initialValue: link.name)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Address", text: $address, prompt: Text("seedpool.org"))
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Name", text: $name, prompt: Text("From the site"))
                } footer: {
                    Text("Leave the name empty to use the site's own title.")
                }
            }
            .navigationTitle(isAdding ? "Add Link" : "Edit Link")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetCancelButton { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(QuickLink.address(from: address) == nil)
                }
            }
        }
        .feedbackBanner()
    }

    private var isAdding: Bool {
        if case .add = mode { return true }
        return false
    }

    private func save() {
        guard let url = QuickLink.address(from: address) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        switch mode {
        case .add:
            onSave(QuickLink(name: trimmed, url: url))
        case var .edit(link):
            link.name = trimmed
            link.url = url
            onSave(link)
        }
        dismiss()
    }
}
