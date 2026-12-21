import Core
import LibraryManagerCore
import SharedUI
import SwiftUI

/// The frame shared by Edit Series and Edit Movie: Cancel and Save, the "Move files?" question
/// when the path changed, its own banner for errors, and no swipe-away with unsaved changes.
public struct MediaEditSheet<Content: View>: View {
    let title: String
    let hasChanges: Bool
    let pathChanged: Bool
    let save: (_ moveFiles: Bool) async -> Bool
    let content: Content

    @State private var isSaving = false
    @State private var askMove = false
    @Environment(\.dismiss) private var dismiss

    public init(title: String, hasChanges: Bool, pathChanged: Bool, save: @escaping (_ moveFiles: Bool) async -> Bool, @ViewBuilder content: () -> Content) {
        self.title = title
        self.hasChanges = hasChanges
        self.pathChanged = pathChanged
        self.save = save
        self.content = content()
    }

    public var body: some View {
        NavigationStack {
            Form { content }
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { SheetCancelButton { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        if isSaving {
                            ProgressView()
                        } else {
                            Button("Save") {
                                if pathChanged {
                                    askMove = true
                                } else {
                                    // Set before the task starts, so a second tap finds Save gone.
                                    isSaving = true
                                    Task { await submit(moveFiles: false) }
                                }
                            }
                            .disabled(!hasChanges || askMove)
                            // Hung on Save, so the question points at it.
                            .confirmationDialog("Move files to the new folder?", isPresented: $askMove, titleVisibility: .visible) {
                                Button("Move") { isSaving = true; Task { await submit(moveFiles: true) } }
                                Button("Don't Move") { isSaving = true; Task { await submit(moveFiles: false) } }
                                Button("Cancel", role: .cancel) {}
                            }
                        }
                    }
                }
                .feedbackBanner()
        }
        .interactiveDismissDisabled(hasChanges || isSaving)
    }

    private func submit(moveFiles: Bool) async {
        isSaving = true
        let saved = await save(moveFiles)
        isSaving = false
        if saved { dismiss() }
    }
}

/// Root folder picker plus folder name, written back as one path in the server's own style.
public struct MediaPathRows: View {
    @Binding var path: String
    let roots: [RootFolder]

    public init(path: Binding<String>, roots: [RootFolder]) {
        _path = path
        self.roots = roots
    }

    public var body: some View {
        let split = FolderPath.split(path, roots: roots.map(\.path))
        let options = rootOptions(including: split.root)
        Picker("Root Folder", selection: Binding(
            get: { split.root },
            set: { path = FolderPath(root: $0, folder: split.folder).joined }
        )) {
            ForEach(options, id: \.self) { Text($0.isEmpty ? "/" : $0).tag($0) }
        }
        TextField("Folder", text: Binding(
            get: { split.folder },
            set: { path = FolderPath(root: split.root, folder: $0).joined }
        ))
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
    }

    private func rootOptions(including current: String) -> [String] {
        var options = roots.map { FolderPath.normalizedRoot($0.path) }
        if !options.contains(current) { options.append(current) }
        return options
    }
}

/// Ticks existing tags or adds a new one, reusing a tag that already has that name.
public struct TagPicker: View {
    let source: any TagSource
    @Binding var selection: Set<Int>
    @Binding var tags: [MediaTag]
    @State private var newLabel = ""
    @State private var isAdding = false
    @Environment(FeedbackCenter.self) private var feedback

    public init(source: any TagSource, selection: Binding<Set<Int>>, tags: Binding<[MediaTag]>) {
        self.source = source
        _selection = selection
        _tags = tags
    }

    public var body: some View {
        List {
            Section {
                HStack {
                    TextField("New Tag", text: $newLabel)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .onSubmit { Task { await add() } }
                    if isAdding {
                        ProgressView()
                    } else {
                        Button("Add") { Task { await add() } }
                            .disabled(TagLabel.normalized(newLabel).isEmpty)
                    }
                }
            }
            Section {
                ForEach(tags.sorted { $0.label < $1.label }) { tag in
                    Button {
                        if selection.contains(tag.id) { selection.remove(tag.id) } else { selection.insert(tag.id) }
                    } label: {
                        HStack {
                            Text(tag.label).foregroundStyle(.primary)
                            Spacer()
                            if selection.contains(tag.id) { Image(systemName: "checkmark").foregroundStyle(.tint) }
                        }
                    }
                }
            }
        }
        .navigationTitle("Tags")
        .navigationBarTitleDisplayMode(.inline)
        // The form's banner is off screen while this page is pushed.
        .feedbackBanner()
    }

    private func add() async {
        let label = TagLabel.normalized(newLabel)
        guard !label.isEmpty else { return }
        if let existing = TagLabel.match(label, in: tags) {
            selection.insert(existing.id)
            newLabel = ""
            return
        }
        isAdding = true
        defer { isAdding = false }
        do throws(APIError) {
            let tag = try await source.createTag(label: label)
            // The list may have reloaded with it already.
            if !tags.contains(where: { $0.id == tag.id }) { tags.append(tag) }
            selection.insert(tag.id)
            newLabel = ""
        } catch {
            feedback.fail(error)
        }
    }
}

/// Tag labels for a set of ids, for the form's Tags row.
public func tagSummary(_ ids: Set<Int>, in tags: [MediaTag]) -> String {
    let labels = tags.filter { ids.contains($0.id) }.map(\.label).sorted()
    if ids.isEmpty { return "None" }
    return labels.isEmpty ? "\(ids.count)" : labels.joined(separator: ", ")
}
