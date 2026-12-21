import Core
import SSHCore
import SharedUI
import SwiftUI

/// Saved commands for this host: its own and every host's, grouped, searchable.
/// A tap runs one its own way (output sheet or terminal); long-press for the other way,
/// Edit, Copy Command and Delete.
struct SnippetsScreen: View {
    let instance: ServiceInstance
    @Environment(FeedbackCenter.self) private var feedback
    @State private var snippets: [Snippet] = []
    @State private var search = ""
    @State private var editing: Snippet?
    /// Set with `editing`, so the sheet's title doesn't flip while it closes after Add.
    @State private var editingIsNew = false
    @State private var showing: Snippet?
    @State private var terminalCommand: String?
    @State private var deleting: Snippet?
    private let store = SnippetStore()

    var body: some View {
        content
            .navigationTitle("Snippets")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Add Snippet", systemImage: "plus") { editing = newSnippet() }
                }
            }
            .onAppear { snippets = store.all() }
            .sheet(item: $editing) { snippet in
                SnippetEditor(snippet: snippet, isNew: editingIsNew,
                              instance: instance, groups: Snippets.groups(snippets)) { saved in
                    store.save(saved)
                    snippets = store.all()
                }
            }
            .sheet(item: $showing) { snippet in
                SnippetOutputSheet(snippet: snippet, instance: instance)
            }
            .navigationDestination(item: $terminalCommand) { command in
                SSHScreens.commandTerminal(instance: instance, command: command)
            }
    }

    @ViewBuilder private var content: some View {
        let sections = Snippets.sections(snippets, host: instance.id, search: search)
        if Snippets.sections(snippets, host: instance.id, search: "").isEmpty {
            ContentUnavailableView {
                Label("No Snippets", systemImage: "chevron.left.forwardslash.chevron.right")
            } description: {
                Text("Save commands you run often, for this host or every host.")
            } actions: {
                Button("Add Snippet") { editing = newSnippet() }
                    .buttonStyle(.borderedProminent)
            }
        } else {
            List {
                ForEach(sections) { section in
                    Section {
                        ForEach(section.snippets) { snippet in
                            row(snippet)
                        }
                    } header: {
                        if let title = section.title { Text(title) }
                    }
                }
            }
            .searchable(text: $search)
            .overlay {
                if sections.isEmpty { ContentUnavailableView.search(text: search) }
            }
        }
    }

    private func row(_ snippet: Snippet) -> some View {
        Button { run(snippet, snippet.run) } label: {
            SnippetRow(snippet: snippet, hostOnly: snippet.host != nil ? instance.name : nil)
        }
        .tint(.primary)
        .contextMenu {
            Button("Show Output", systemImage: "text.alignleft") { run(snippet, .output) }
            Button("Run in Terminal", systemImage: "terminal") { run(snippet, .terminal) }
            Button("Edit", systemImage: "pencil") {
                editingIsNew = false
                editing = snippet
            }
            Button("Copy Command", systemImage: "doc.on.doc") {
                UIPasteboard.general.string = snippet.command
                feedback.succeed("Copied")
            }
            Divider()
            Button("Delete", systemImage: "trash", role: .destructive) { deleting = snippet }
        }
        .confirmation("Delete \(snippet.name)?", for: snippet, pending: $deleting) { pending in
            Button("Delete", role: .destructive) {
                store.remove(pending.id)
                snippets = store.all()
                feedback.succeed("Deleted \(pending.name)")
            }
        }
    }

    private func newSnippet() -> Snippet {
        editingIsNew = true
        return Snippet(name: "", command: "")
    }

    private func run(_ snippet: Snippet, _ way: SnippetRun) {
        switch way {
        case .output: showing = snippet
        case .terminal: terminalCommand = snippet.command
        }
    }
}

private struct SnippetRow: View {
    let snippet: Snippet
    /// The host's name when the snippet is only for this host.
    let hostOnly: String?

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(snippet.name)
                Text(firstLine)
                    .font(.footnote.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let hostOnly {
                    Text("Only on \(hostOnly)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Image(systemName: snippet.run == .terminal ? "terminal" : "text.alignleft")
                .foregroundStyle(.secondary)
                .accessibilityLabel(snippet.run == .terminal ? "Opens in Terminal" : "Shows Output")
        }
        .contentShape(Rectangle())
    }

    private var firstLine: String {
        let lines = snippet.command.split(whereSeparator: \.isNewline)
        guard let first = lines.first else { return "" }
        return lines.count > 1 ? "\(first) …" : String(first)
    }
}
