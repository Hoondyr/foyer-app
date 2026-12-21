import Core
import LibraryManagerCore
import SharedUI
import SwiftUI

/// Which files the edit form is open for.
public struct FileEditRequest: Identifiable {
    public let id = UUID()
    public let files: [MediaFile]

    public init(files: [MediaFile]) {
        self.files = files
    }
}

/// Edits quality, languages, release group and (Sonarr) release type for one file or many.
/// A field the files don't all share starts as "Unchanged"; only changed fields are saved.
public struct FileEditForm: View {
    let files: [MediaFile]
    let showsReleaseType: Bool
    /// Lidarr's files have no languages.
    let showsLanguages: Bool
    let save: (FileEdit) async -> Bool

    @State private var draft: FileEditDraft
    @State private var lists: QualityLanguageData
    @State private var isSaving = false
    @Environment(\.dismiss) private var dismiss

    public init(
        files: [MediaFile], source: any QualityLanguageSource, showsReleaseType: Bool, showsLanguages: Bool = true,
        save: @escaping (FileEdit) async -> Bool
    ) {
        self.files = files
        self.showsReleaseType = showsReleaseType
        self.showsLanguages = showsLanguages
        self.save = save
        _draft = State(initialValue: FileEditDraft(files: files))
        _lists = State(initialValue: QualityLanguageData(source: source))
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        QualityPickerList(data: lists, selectedID: draft.qualityID) { draft.qualityID = $0.id }
                    } label: {
                        LabeledContent("Quality", value: qualityText)
                    }
                    if showsLanguages {
                        NavigationLink {
                            LanguagePickerList(data: lists, selection: Binding(
                                get: { draft.languageIDs ?? [] },
                                set: { draft.languageIDs = $0 }
                            ), filesOnly: true)
                        } label: {
                            LabeledContent("Languages", value: languagesText)
                        }
                    }
                    resetButton(.quality, "Reset Quality")
                    if showsLanguages { resetButton(.languages, "Reset Languages") }
                } footer: {
                    if files.count > 1 { Text("Fields marked Unchanged stay as each file has them.") }
                }

                Section("Release Group") {
                    TextField("Release Group", text: Binding(
                        get: { draft.releaseGroup ?? "" },
                        set: { draft.releaseGroup = $0 }
                    ), prompt: Text(draft.releaseGroup == nil && files.count > 1 ? "Unchanged" : "None"))
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    resetButton(.releaseGroup, "Reset")
                }

                if showsReleaseType {
                    Section {
                        Picker("Release Type", selection: $draft.releaseType) {
                            if draft.releaseType == nil { Text("Unchanged").tag(FileReleaseType?.none) }
                            ForEach(releaseTypes, id: \.self) { type in
                                Text(type.title ?? "Unknown").tag(Optional(type))
                            }
                        }
                        resetButton(.releaseType, "Reset")
                    }
                }
            }
            .navigationTitle(files.count == 1 ? "Edit File" : "Edit \(files.count) Files")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetCancelButton { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
                        ProgressView()
                    } else {
                        Button("Save") {
                            // Set before the task starts, so a second tap finds Save gone.
                            isSaving = true
                            Task { await submit() }
                        }
                        .disabled(edit.isEmpty)
                    }
                }
            }
            // The app's banner sits under this sheet, so the form shows its own for save errors.
            .feedbackBanner()
            .task {
                guard showsLanguages else { return await lists.loadQualities() }
                async let qualities: Void = lists.loadQualities()
                async let languages: Void = lists.loadLanguages()
                _ = await (qualities, languages)
            }
        }
        // A swipe down would throw away the edit without asking.
        .interactiveDismissDisabled(!edit.isEmpty || isSaving)
    }

    /// Puts one field back where it started; shown only once the field is changed.
    @ViewBuilder
    private func resetButton(_ field: FileEditDraft.Field, _ title: String) -> some View {
        if draft.isChanged(field) {
            Button(title) { draft.reset(field) }
        }
    }

    private var edit: FileEdit {
        draft.edit(qualities: lists.qualities ?? [], languages: lists.languages ?? [])
    }

    private var releaseTypes: [FileReleaseType] {
        let base: [FileReleaseType] = [.singleEpisode, .multiEpisode, .seasonPack]
        return draft.releaseType == .unknown ? base + [.unknown] : base
    }

    private var qualityText: String {
        guard let id = draft.qualityID else { return "Unchanged" }
        if let name = lists.qualities?.first(where: { $0.id == id })?.name { return name }
        return files.first { $0.qualityID == id }?.qualityName ?? "Unknown"
    }

    private var languagesText: String {
        guard let ids = draft.languageIDs else { return "Unchanged" }
        if ids.isEmpty { return "None" }
        if let languages = lists.languages {
            return languages.filter { ids.contains($0.id) }.map(\.name).joined(separator: ", ")
        }
        return files.first.map { $0.languages.joined(separator: ", ") } ?? ""
    }

    private func submit() async {
        isSaving = true
        let saved = await save(edit)
        isSaving = false
        if saved { dismiss() }
    }
}
