import Core
import LibraryManagerCore
import LibraryManagerUI
import RadarrCore
import SharedUI
import SwiftUI

struct MovieDetailScreen: View {
    let session: RadarrSession
    let onChange: (Movie) -> Void
    let onDelete: () -> Void

    @State private var model: MovieDetailModel
    @State private var showFullOverview = false
    @State private var confirmDelete = false
    @State private var successTick = 0
    @State private var releaseSearch: ReleaseSearchRequest?
    @State private var bulkPrompt: FileDeletePrompt?
    @State private var editRequest: FileEditRequest?
    @State private var renaming: RenameRequest?
    @State private var editing = false
    @State private var profiles: [QualityProfile] = []
    @State private var history: ItemHistoryModel
    @State private var selectedEvent: HistoryItem?
    @State private var pendingFailure: HistoryItem?
    @Environment(FeedbackCenter.self) private var feedback
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss

    init(movieID: Int, session: RadarrSession, onChange: @escaping (Movie) -> Void, onDelete: @escaping () -> Void) {
        self.session = session
        self.onChange = onChange
        self.onDelete = onDelete
        _model = State(initialValue: MovieDetailModel(movieID: movieID, client: session.client))
        let client = session.client
        let instance = session.instance
        _history = State(initialValue: ItemHistoryModel(
            load: { () async throws(APIError) -> [HistoryItem] in RadarrHistory.items(try await client.history(movieID: movieID), instance: instance) },
            markFailed: { (item: HistoryItem) async throws(APIError) -> Void in try await client.markHistoryFailed(id: item.serverID) }
        ))
    }

    var body: some View {
        LoadableView(model.movie, isEmpty: { _ in false }, emptyTitle: "", retry: { await model.load() }) { movie in
            List {
                Section {
                    header(movie)
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)

                Section {
                    if model.files.isEmpty, let download = model.download {
                        DownloadStatusView(state: download)
                    } else if model.files.isEmpty {
                        MovieFileStatus(movie: movie)
                    } else {
                        ForEach(model.files) { file in
                            movieFileRow(file)
                        }
                    }
                } header: {
                    HStack {
                        Text("Files")
                        Spacer()
                        if model.files.count > 1 {
                            Button(model.selection.isSelecting ? "Done" : "Select") {
                                withAnimation {
                                    if model.selection.isSelecting { model.selection.end() } else { model.selection.isSelecting = true }
                                }
                            }
                            .font(.footnote)
                            .textCase(nil)
                        }
                    }
                } footer: {
                    if model.selection.isSelecting {
                        HStack {
                            Text("\(model.selection.ids.count) selected")
                            Spacer()
                            Button("Edit", systemImage: "pencil") {
                                editRequest = FileEditRequest(files: model.files.filter { model.selection.ids.contains($0.id) })
                            }
                            .disabled(model.selection.ids.isEmpty)
                            Button("Delete", systemImage: "trash", role: .destructive) {
                                bulkPrompt = FileDeletePrompt(files: model.files.filter { model.selection.ids.contains($0.id) })
                            }
                            .disabled(model.selection.ids.isEmpty)
                            .fileDeleteConfirmation($bulkPrompt) { ids in Task { await deleteFiles(ids) } }
                        }
                    }
                }

                // Sections other services add below Files, such as Bazarr's Subtitles card.
                ForEach(environment.addOns(for: session.instance)) { addOn in
                    addOn.module.movieSection(movieID: movie.id, instance: addOn.instance, context: environment.context)
                }

                if !model.extras.isEmpty {
                    Section("Extra Files") {
                        ForEach(model.extras) { extra in
                            LabeledContent {
                                Text(extra.type.map { $0.capitalized } ?? "")
                            } label: {
                                Text(extra.relativePath ?? "File \(extra.id)")
                                    .font(.callout)
                                    .lineLimit(2)
                                    .truncationMode(.middle)
                            }
                        }
                    }
                }

                Section("Releases") {
                    releaseRow("In Cinemas", movie.inCinemas)
                    releaseRow("Digital", movie.digitalRelease)
                    releaseRow("Physical", movie.physicalRelease)
                }

                HistorySection(model: history, scope: .movie, allTitle: "History", selected: $selectedEvent, pendingFailure: $pendingFailure)
            }
            .listStyle(.insetGrouped)
        }
        .refreshable {
            await model.refreshFromDownloadClient()
            await model.load()
            await history.load()
        }
        .historyInteractions(selected: $selectedEvent, pendingFailure: $pendingFailure) { (item: HistoryItem) async throws(APIError) -> Void in
            try await history.markFailed(item)
        }
        .navigationTitle(model.movie.value?.title ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // The header shows the full name, so the bar shows none.
            // The title stays set for the back button's history menu.
            ToolbarItem(placement: .principal) { Color.clear.frame(width: 0, height: 0).accessibilityHidden(true) }
            if let movie = model.movie.value {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button(movie.monitored ? "Unmonitor" : "Monitor", systemImage: movie.monitored ? "bookmark.fill" : "bookmark") {
                        Task { await run { await model.toggleMonitored() } }
                    }
                    Button("Search", systemImage: "magnifyingglass") {
                        startSearch(movie.title) { () async throws(APIError) -> Int? in try await session.client.searchMovie(id: movie.id) }
                    }
                    Button("Interactive Search", systemImage: "list.bullet.rectangle") {
                        releaseSearch = ReleaseSearchRequest(MovieReleaseSearch(client: session.client, movie: movie))
                    }
                    MoreMenu {
                        Button("Refresh & Scan", systemImage: "arrow.clockwise") { refreshAndScan(movie) }
                        Button("Edit", systemImage: "pencil") { editing = true }
                        if !model.files.isEmpty {
                            Button("Rename Files", systemImage: "pencil.and.list.clipboard") {
                                let client = session.client
                                renaming = RenameRequest { () async throws(APIError) -> [RenamePreview] in try await client.renamePreview(movieID: movie.id) }
                            }
                        }
                        Button("Delete", systemImage: "trash", role: .destructive) { confirmDelete = true }
                    }
                    // Hung on the menu, so the question points at it rather than the top of the screen.
                    .confirmationDialog("Delete \(model.movie.value?.title ?? "movie")?", isPresented: $confirmDelete, titleVisibility: .visible) {
                        Button("Delete", role: .destructive) { Task { await delete(files: false) } }
                        Button("Delete and Remove Files", role: .destructive) { Task { await delete(files: true) } }
                    }
                }
            }
        }
        .sensoryFeedback(.success, trigger: successTick)
        .sheet(item: $releaseSearch) { InteractiveSearchScreen(search: $0.search) }
        .sheet(isPresented: $editing) {
            if let movie = model.movie.value {
                MovieEditForm(movie: movie, client: session.client) { draft, moveFiles in
                    await saveEdit(draft, moveFiles: moveFiles, title: movie.title)
                }
            }
        }
        .sheet(item: $renaming) { request in
            RenameFilesSheet(model: request.model) { ids in
                if let movie = model.movie.value { renameFiles(ids, movie: movie) }
            }
        }
        .sheet(item: $editRequest) { request in
            FileEditForm(files: request.files, source: session.client, showsReleaseType: false) { edit in
                await saveFiles(edit, ids: request.files.map(\.id))
            }
        }
        .onChange(of: model.movie.value) { _, movie in
            if let movie { onChange(movie) }
        }
        .pollingDownloads { await model.refreshDownloads() }
        .task {
            if case .idle = model.movie { await model.load() }
            // On its own check, so a history load cut short by leaving the screen runs again on return.
            if case .idle = history.state { await history.load() }
            // Names the profile in the header chip; the chip stays hidden if this fails.
            if profiles.isEmpty { profiles = (try? await session.client.qualityProfiles()) ?? [] }
        }
    }

    @ViewBuilder
    private func movieFileRow(_ file: MovieFile) -> some View {
        if model.selection.isSelecting {
            Button {
                model.selection.toggle(file.id)
            } label: {
                FileCard(file: file, episodes: nil, isSelecting: true, isSelected: model.selection.ids.contains(file.id))
            }
            .buttonStyle(.plain)
        } else {
            MovieFileRow(file: file, edit: { editRequest = FileEditRequest(files: [file]) }) { ids in Task { await deleteFiles(ids) } }
        }
    }

    private func saveFiles(_ edit: FileEdit, ids: [Int]) async -> Bool {
        feedback.tap()
        model.lastActionError = nil
        if await model.updateFiles(ids: ids, with: edit) {
            feedback.succeed(ids.count == 1 ? "Saved file" : "Saved \(ids.count) files")
            return true
        }
        if let error = model.lastActionError {
            model.lastActionError = nil
            if error != .cancelled { feedback.fail(error) }
        }
        return false
    }

    private func deleteFiles(_ ids: [Int]) async {
        await run { _ = await model.deleteFiles(ids: ids) }
    }

    private func header(_ movie: Movie) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack(alignment: .bottomLeading) {
                BackdropView(source: CoverImages.source(movie.images, type: .fanart, connection: session.connection), height: 220)
                    .overlay(LinearGradient(colors: [.black.opacity(0.2), .black.opacity(0.35), .black.opacity(0.85)], startPoint: .top, endPoint: .bottom))
                HStack(alignment: .bottom, spacing: 14) {
                    PosterView(source: CoverImages.source(movie.images, type: .poster, connection: session.connection), width: 96)
                        .shadow(radius: 6)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(movie.title).font(.title2.bold()).lineLimit(2)
                        Text([movie.year.map(String.init), movie.runtime.flatMap { $0 > 0 ? "\($0) min" : nil }, movie.studio]
                            .compactMap { $0 }.joined(separator: " · "))
                            .font(.subheadline)
                            .lineLimit(2)
                        if let profile = QualityProfile.name(of: movie.qualityProfileId, in: profiles) {
                            ProfileChip(name: profile) { editing = true }
                                .padding(.top, 2)
                        }
                    }
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.6), radius: 3, y: 1)
                }
                .padding(16)
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            if let overview = movie.overview, !overview.isEmpty {
                Text(overview)
                    .font(.callout)
                    .lineLimit(showFullOverview ? nil : 4)
                    .onTapGesture { withAnimation { showFullOverview.toggle() } }
                    .padding(.horizontal, 4)
            }
        }
        .padding(.vertical, 8)
    }

    private static let releaseDayStyle: Date.FormatStyle = {
        var style = Date.FormatStyle.dateTime.day().month().year()
        style.timeZone = TimeZone(identifier: "UTC")!
        return style
    }()

    @ViewBuilder
    private func releaseRow(_ label: String, _ date: Date?) -> some View {
        LabeledContent(label) {
            if let date {
                // Release days arrive as UTC midnight; show that day, not the local shift of it.
                Text(date, format: Self.releaseDayStyle)
            } else {
                Text("Unknown").foregroundStyle(.tertiary)
            }
        }
    }

    /// Starts a server search and follows it in the feedback banner.
    private func startSearch(_ label: String, _ start: @escaping () async throws(APIError) -> Int?) {
        let client = session.client
        Task {
            await feedback.search(label, start: start, status: { id async throws(APIError) in try await client.commandStatus(id: id) })
        }
    }

    private func saveEdit(_ draft: MovieEditDraft, moveFiles: Bool, title: String) async -> Bool {
        feedback.tap()
        model.lastActionError = nil
        if await model.save(draft, moveFiles: moveFiles) {
            feedback.succeed("Saved \(title)")
            return true
        }
        if let error = model.lastActionError {
            model.lastActionError = nil
            if error != .cancelled { feedback.fail(error) }
        }
        return false
    }

    /// RefreshMovie rescans the disk too; the banner follows it and the screen reloads when it ends.
    private func refreshAndScan(_ movie: Movie) {
        let client = session.client
        Task {
            await feedback.command(
                .refresh(movie.title),
                start: { () async throws(APIError) -> Int? in try await client.refreshMovie(id: movie.id) },
                status: { id async throws(APIError) in try await client.commandStatus(id: id) }
            )
            await model.load()
        }
    }

    private func renameFiles(_ ids: [Int], movie: Movie) {
        let client = session.client
        Task {
            await feedback.command(
                .rename(movie.title),
                start: { () async throws(APIError) -> Int? in try await client.renameFiles(movieID: movie.id, fileIDs: ids) },
                status: { id async throws(APIError) in try await client.commandStatus(id: id) }
            )
            await model.load()
        }
    }

    private func run(_ action: () async -> Void) async {
        feedback.tap()
        model.lastActionError = nil
        await action()
        if let error = model.lastActionError {
            model.lastActionError = nil
            if error != .cancelled { feedback.fail(error) }
        } else {
            successTick += 1
        }
    }

    private func delete(files: Bool) async {
        if await model.delete(deleteFiles: files) {
            onDelete()
            dismiss()
        } else if let error = model.lastActionError {
            model.lastActionError = nil
            if error != .cancelled { feedback.fail(error) }
        }
    }
}

/// A movie file that opens File Details on tap and confirms its own delete from the long-press menu.
private struct MovieFileRow: View {
    let file: MovieFile
    let edit: () -> Void
    let delete: ([Int]) -> Void
    @State private var prompt: FileDeletePrompt?

    var body: some View {
        NavigationLink {
            FileDetailsScreen(file: file, episodes: nil)
        } label: {
            FileCard(file: file, episodes: nil)
        }
        .contextMenu {
            FileContextMenu(file: file, edit: edit) { prompt = FileDeletePrompt(files: [file]) }
        }
        .fileDeleteConfirmation($prompt, delete: delete)
    }
}
