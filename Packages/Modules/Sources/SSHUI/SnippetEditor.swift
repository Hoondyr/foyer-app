import Core
import SSHCore
import SharedUI
import SwiftUI

/// Add or edit a snippet: name, command, group, which hosts, and how it opens.
struct SnippetEditor: View {
    let isNew: Bool
    let instance: ServiceInstance
    let groups: [String]
    let save: @MainActor (Snippet) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Snippet
    @State private var confirmCancel = false
    private let original: Snippet

    init(snippet: Snippet, isNew: Bool, instance: ServiceInstance, groups: [String], save: @escaping @MainActor (Snippet) -> Void) {
        self.isNew = isNew
        self.instance = instance
        self.groups = groups
        self.save = save
        original = snippet
        _draft = State(initialValue: snippet)
    }

    private var trimmed: Snippet {
        var snippet = draft
        snippet.name = snippet.name.trimmingCharacters(in: .whitespacesAndNewlines)
        snippet.command = snippet.command.trimmingCharacters(in: .whitespacesAndNewlines)
        snippet.group = snippet.group.trimmingCharacters(in: .whitespacesAndNewlines)
        return snippet
    }

    private var canSave: Bool { !trimmed.name.isEmpty && !trimmed.command.isEmpty }
    private var isDirty: Bool { trimmed != original }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $draft.name)
                }
                Section("Command") {
                    TextField("docker ps", text: $draft.command, axis: .vertical)
                        .font(.body.monospaced())
                        .lineLimit(3...12)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                }
                Section {
                    HStack {
                        TextField("Group", text: $draft.group)
                        if !groups.isEmpty {
                            Menu("Pick a Group", systemImage: "list.bullet") {
                                ForEach(groups, id: \.self) { group in
                                    Button(group) { draft.group = group }
                                }
                            }
                            .labelStyle(.iconOnly)
                        }
                    }
                    Picker("Hosts", selection: $draft.host) {
                        Text("All SSH Hosts").tag(UUID?.none)
                        Text("Only \(instance.name)").tag(UUID?.some(instance.id))
                    }
                    Picker("Opens In", selection: $draft.run) {
                        ForEach(SnippetRun.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    if draft.run == .output {
                        Toggle("Run While Locked", isOn: $draft.runsWhileLocked)
                    }
                } footer: {
                    Text("Commands that ask for a password or other input need Terminal. Show Output snippets can also run from Shortcuts and Siri. Run While Locked lets them do that without unlocking your iPhone.")
                }
            }
            .navigationTitle(isNew ? "New Snippet" : "Edit Snippet")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(isDirty)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetCancelButton {
                        if isDirty { confirmCancel = true } else { dismiss() }
                    }
                    .confirmationDialog("Discard your changes?", isPresented: $confirmCancel, titleVisibility: .visible) {
                        Button("Discard Changes", role: .destructive) { dismiss() }
                        Button("Keep Editing", role: .cancel) {}
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isNew ? "Add" : "Save") {
                        save(trimmed)
                        dismiss()
                    }
                    .disabled(!canSave)
                }
            }
        }
    }
}
