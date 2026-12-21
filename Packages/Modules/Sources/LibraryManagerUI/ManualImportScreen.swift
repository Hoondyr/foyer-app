import Core
import LibraryManagerCore
import SharedUI
import SwiftUI

/// Manual import for one download: every file the server found, which ones to import, and an
/// editor for each. Shown as a sheet from Activity.
public struct ManualImportScreen: View {
    private enum BulkField: String, Identifiable {
        case media, season, album, quality, languages
        var id: String { rawValue }
    }

    let title: String
    let source: ImportSource
    let makeImporter: @Sendable () async throws(APIError) -> any ManualImporting
    let onImported: @MainActor () -> Void
    let onStarted: @MainActor () -> Void
    let isPushed: Bool

    @Environment(FeedbackCenter.self) private var feedback
    @Environment(\.dismiss) private var dismiss
    @State private var importer: (any ManualImporting)?
    @State private var data: ImportPickerData?
    @State private var state: Loadable<ManualImportModel> = .idle
    @State private var editing: ManualImportFile?
    @State private var bulk: BulkField?
    @State private var confirmProblems = false
    @State private var isImporting = false
    @State private var query = ""

    /// - Parameter isPushed: pushed inside another sheet's stack (the folder sheet), so it
    ///   brings no stack or X of its own and Back returns to the folders.
    public init(
        title: String,
        source: ImportSource,
        isPushed: Bool = false,
        onStarted: @escaping @MainActor () -> Void = {},
        onImported: @escaping @MainActor () -> Void,
        makeImporter: @escaping @Sendable () async throws(APIError) -> any ManualImporting
    ) {
        self.title = title
        self.source = source
        self.onImported = onImported
        self.onStarted = onStarted
        self.isPushed = isPushed
        self.makeImporter = makeImporter
    }

    public var body: some View {
        Group {
            if isPushed {
                screen
            } else {
                NavigationStack { screen }
            }
        }
        .task {
            guard case .idle = state else { return }
            await load()
        }
        .sheet(item: $editing) { file in
            if let model = state.value, let data {
                ImportFileEditor(file: file, kind: model.kind, data: data, recheck: recheck) { edits in
                    Task { await applyAndRecheck(edits, to: [file.id]) }
                }
            }
        }
        .sheet(item: $bulk) { field in
            if let model = state.value, let data {
                NavigationStack { bulkPicker(field, model: model, data: data) }
            }
        }
    }

    private var screen: some View {
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .feedbackBanner()
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        switch state {
        case .idle, .loading(previous: .none):
            ProgressView("Finding files…").frame(maxWidth: .infinity, maxHeight: .infinity)
        case let .failed(error, previous: .none):
            ContentUnavailableView {
                Label("Couldn't Load Files", systemImage: "exclamationmark.triangle")
            } description: {
                Text("\(error.userMessage)\n\nManual import needs Sonarr v4, Radarr v5 or Lidarr v2. For older servers, use the web UI.")
            } actions: {
                Button("Try Again") { Task { await load() } }
            }
        default:
            if let model = state.value {
                if model.files.isEmpty {
                    ContentUnavailableView(
                        "No Files Found",
                        systemImage: "doc",
                        description: Text(source.isFolder ? "The server found no media files in this folder." : "The server found no media files for this download.")
                    )
                } else {
                    fileList(model)
                }
            }
        }
    }

    private func fileList(_ model: ManualImportModel) -> some View {
        let shown = model.shownFiles(matching: query)
        return List {
            if let reason = model.blockReason {
                Label(reason, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
            ForEach(shown) { file in
                ImportFileCard(
                    file: file,
                    kind: model.kind,
                    isSelected: model.selection.contains(file.id),
                    toggle: { toggle(file.id) },
                    edit: { editing = file }
                )
            }
        }
        .listStyle(.plain)
        .overlay {
            if shown.isEmpty, !query.isEmpty { ContentUnavailableView.search(text: query) }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search Files")
        .navigationSubtitle(model.statusLine)
    }

    /// Top-right Import. The problem question hangs on it, so it points at the button.
    private func importButton(_ model: ManualImportModel) -> some View {
        Button {
            if model.selectedWithProblems.isEmpty {
                Task { await startImport() }
            } else {
                confirmProblems = true
            }
        } label: {
            if isImporting { ProgressView() } else { Text("Import") }
        }
        .disabled(!model.canImport || isImporting)
        .accessibilityLabel(model.importTitle)
        .confirmationDialog(problemTitle, isPresented: $confirmProblems, titleVisibility: .visible) {
            Button("Import Anyway", role: .destructive) { Task { await startImport() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(problemList)
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if !isPushed {
            ToolbarItem(placement: .cancellationAction) {
                SheetCancelButton { dismiss() }
            }
        }
        if let model = state.value, !model.files.isEmpty {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Section("Import Mode") {
                        Picker("Import Mode", selection: Binding(
                            get: { model.mode },
                            set: { mode in update { $0.mode = mode }; feedback.selection() }
                        )) {
                            ForEach(ImportMode.allCases, id: \.self) { mode in
                                Label(mode.title, systemImage: mode == .copy ? "link" : "arrow.right").tag(mode)
                            }
                        }
                    }
                    Section {
                        // While searching, Select All ticks the files the search shows.
                        Button(query.isEmpty ? "Select All" : "Select Shown", systemImage: "checkmark.circle") {
                            update { model in
                                let shown = model.shownFiles(matching: query)
                                model.select(shown)
                            }
                            feedback.selection()
                        }
                        Button("Select None", systemImage: "circle") { update { $0.selectNone() }; feedback.selection() }
                    }
                    Section("Set for Selected") {
                        switch model.kind {
                        case .series:
                            Button("Series", systemImage: "tv") { bulk = .media }
                            Button("Season", systemImage: "number") { bulk = .season }
                                .disabled(sharedSeriesID(model) == nil)
                        case .movie:
                            Button("Movie", systemImage: "film") { bulk = .media }
                        case .artist:
                            Button("Artist", systemImage: "music.mic") { bulk = .media }
                            Button("Album", systemImage: "square.stack") { bulk = .album }
                                .disabled(sharedSeriesID(model) == nil)
                        }
                        Button("Quality", systemImage: "sparkles.tv") { bulk = .quality }
                        if model.kind != .artist {
                            Button("Languages", systemImage: "globe") { bulk = .languages }
                        }
                    }
                    .disabled(model.selection.isEmpty)
                } label: {
                    Label("More", systemImage: "ellipsis")
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                importButton(model)
            }
        }
    }

    // MARK: Bulk edits

    @ViewBuilder
    private func bulkPicker(_ field: BulkField, model: ManualImportModel, data: ImportPickerData) -> some View {
        let ids = model.selection
        switch field {
        case .media:
            MediaPickerList(kind: model.kind, data: data, selectedID: nil) { choice in
                Task { await applyAndRecheck([.media(id: choice.id, title: choice.title, year: choice.year)], to: ids) }
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { SheetCancelButton { bulk = nil } } }
        case .season:
            if let seriesID = sharedSeriesID(model) {
                BulkSeasonPicker(data: data, seriesID: seriesID) { season in
                    Task { await applyAndRecheck([.season(season)], to: ids) }
                }
            }
        case .album:
            if let artistID = sharedSeriesID(model) {
                AlbumPickerList(data: data, artistID: artistID, selectedID: nil) { album in
                    Task { await applyAndRecheck([.album(id: album.id, title: album.title)], to: ids) }
                }
                .toolbar { ToolbarItem(placement: .cancellationAction) { SheetCancelButton { bulk = nil } } }
            }
        case .quality:
            QualityPickerList(data: data, selectedID: nil) { quality in
                Task { await applyAndRecheck([.quality(quality)], to: ids) }
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { SheetCancelButton { bulk = nil } } }
        case .languages:
            BulkLanguagePicker(data: data) { languages in
                Task { await applyAndRecheck([.languages(languages)], to: ids) }
            }
        }
    }

    /// The series (or artist) every selected file is matched to, if they all share one.
    private func sharedSeriesID(_ model: ManualImportModel) -> Int? {
        let ids = Set(model.selectedFiles.map(\.mediaID))
        guard ids.count == 1, let only = ids.first else { return nil }
        return only
    }

    // MARK: Actions

    private func update(_ change: (inout ManualImportModel) -> Void) {
        guard var model = state.value else { return }
        change(&model)
        state = .loaded(model)
    }

    private func toggle(_ id: String) {
        update { $0.toggle(id) }
        feedback.selection()
    }

    private func load() async {
        state = .loading(previous: state.value)
        do throws(APIError) {
            let importer: any ManualImporting
            if let existing = self.importer {
                importer = existing
            } else {
                importer = try await makeImporter()
                self.importer = importer
            }
            if data == nil { data = ImportPickerData(importer: importer) }
            let files = try await importer.files(source)
            state = .loaded(ManualImportModel(kind: importer.kind, files: files))
        } catch {
            state = .failed(error, previous: state.value)
        }
    }

    /// The server's check of one file, for the editor to fill in a match. nil if it fails.
    private func recheck(_ file: ManualImportFile) async -> ManualImportFile? {
        guard let importer else { return nil }
        return try? await importer.reprocess([file]).first
    }

    /// Applies the edits, then asks the server to re-check the changed files.
    private func applyAndRecheck(_ edits: [ImportEdit], to ids: Set<String>) async {
        guard !edits.isEmpty, let importer, var model = state.value else { return }
        var changedIDs = Set<String>()
        for edit in edits {
            for file in model.apply(edit, to: ids) { changedIDs.insert(file.id) }
        }
        state = .loaded(model)
        let changed = model.files.filter { changedIDs.contains($0.id) }
        guard !changed.isEmpty else { return }

        feedback.begin(changed.count == 1 ? "Checking file…" : "Checking \(changed.count) files…")
        do throws(APIError) {
            let reply = try await importer.reprocess(changed)
            update { $0.merge(rechecked: reply) }
            let problems = (state.value?.files ?? []).filter { changedIDs.contains($0.id) && !$0.rejections.isEmpty }.count
            feedback.succeed(problems == 0 ? "Ready to import" : (problems == 1 ? "1 file still has problems" : "\(problems) files still have problems"))
        } catch {
            feedback.fail(error)
        }
    }

    private func startImport() async {
        guard let importer, let model = state.value, model.canImport else { return }
        let files = model.selectedFiles
        let count = files.count
        isImporting = true
        feedback.tap()
        feedback.begin(ImportFeedback.working(count: count))
        let id: Int?
        do throws(APIError) {
            id = try await importer.startImport(files, mode: model.mode)
        } catch {
            isImporting = false
            feedback.fail(error)
            return
        }
        onStarted()
        dismiss()
        let feedback = feedback
        let onImported = onImported
        Task { @MainActor in
            var outcome: CommandOutcome?
            if let id {
                outcome = await CommandTracker().wait(for: id) { (id: Int) async throws(APIError) -> CommandStatus in
                    try await importer.commandStatus(id: id)
                }
            }
            let result = ImportFeedback.result(outcome, count: count)
            if result.isFailure { feedback.fail(result.text) } else { feedback.succeed(result.text) }
            onImported()
        }
    }

    private var problemTitle: String {
        let count = state.value?.selectedWithProblems.count ?? 0
        return count == 1 ? "Import 1 file with problems?" : "Import \(count) files with problems?"
    }

    private var problemList: String {
        (state.value?.selectedWithProblems ?? [])
            .map { "\($0.relativePath): \($0.rejections.first ?? "")" }
            .joined(separator: "\n")
    }
}

/// Picks one season for every selected file.
private struct BulkSeasonPicker: View {
    let data: ImportPickerData
    let seriesID: Int
    let onPick: (Int) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        PickerContent(items: data.episodes[seriesID].map { _ in data.seasons(seriesID: seriesID) }, error: data.error) { seasons in
            List(seasons, id: \.self) { number in
                Button(number == 0 ? "Specials" : "Season \(number)") {
                    onPick(number)
                    dismiss()
                }
                .foregroundStyle(.primary)
            }
        }
        .navigationTitle("Season")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { SheetCancelButton { dismiss() } } }
        .task { await data.loadEpisodes(seriesID: seriesID) }
    }
}

/// Picks the languages for every selected file.
private struct BulkLanguagePicker: View {
    let data: ImportPickerData
    let onDone: ([LanguageOption]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selection: Set<Int> = []

    var body: some View {
        LanguagePickerList(data: data, selection: $selection)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetCancelButton { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Set") {
                        onDone((data.languages ?? []).filter { selection.contains($0.id) })
                        dismiss()
                    }
                    .disabled(selection.isEmpty)
                }
            }
    }
}

private extension ImportSource {
    var isFolder: Bool {
        if case .folder = self { true } else { false }
    }
}
