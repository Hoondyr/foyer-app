import Core
import LibraryManagerCore
import LibraryManagerUI
import LidarrCore
import SharedUI
import SwiftUI

/// One album: cover, facts, tracks by disc, and history.
struct AlbumDetailScreen: View {
    let session: LidarrSession
    var onChange: ((Album) -> Void)?

    @State private var model: AlbumDetailModel
    @State private var successTick = 0
    @State private var history: ItemHistoryModel
    @State private var selectedEvent: HistoryItem?
    @State private var pendingFailure: HistoryItem?
    @State private var releaseSearch: ReleaseSearchRequest?
    @State private var editRequest: FileEditRequest?
    @State private var bulkPrompt: FileDeletePrompt?
    @State private var detailsFile: MediaFile?
    @Environment(FeedbackCenter.self) private var feedback

    init(albumID: Int, session: LidarrSession, artist: Artist? = nil, onChange: ((Album) -> Void)? = nil) {
        self.session = session
        self.onChange = onChange
        let model = AlbumDetailModel(albumID: albumID, client: session.client, artist: artist)
        _model = State(initialValue: model)
        let client = session.client
        let instance = session.instance
        let knownArtistID = artist?.id
        _history = State(initialValue: ItemHistoryModel(
            load: { () async throws(APIError) -> [HistoryItem] in
                // Opened from Calendar or History the artist isn't known yet, so the album names it.
                let artistID: Int
                if let knownArtistID { artistID = knownArtistID } else { artistID = try await client.album(id: albumID).artistId }
                return LidarrHistory.albumItems(try await client.history(artistID: artistID, albumID: albumID), instance: instance)
            },
            markFailed: { (item: HistoryItem) async throws(APIError) -> Void in try await client.markHistoryFailed(id: item.serverID) }
        ))
    }

    var body: some View {
        LoadableView(model.album, isEmpty: { _ in false }, emptyTitle: "", retry: { await model.load() }) { album in
            List {
                Section {
                    header(album)
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)

                if model.tracks.isEmpty {
                    Section {
                        Text("No tracks listed for this album.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                ForEach(model.media, id: \.self) { medium in
                    Section(model.media.count > 1 ? "Disc \(medium)" : "Tracks") {
                        ForEach(model.tracksByMedium[medium] ?? []) { track in
                            TrackRow(track: track, isMonitored: album.monitored && (model.artist?.monitored ?? true), isReleased: isReleased(album), download: model.download)
                                .contextMenu {
                                    if let file = model.files.first(where: { $0.id == track.trackFileId }) {
                                        Button("File Details", systemImage: "doc.text.magnifyingglass") { detailsFile = file }
                                    }
                                }
                        }
                    }
                }

                if !model.files.isEmpty {
                    filesSection
                }

                HistorySection(model: history, scope: .series, allTitle: "History", selected: $selectedEvent, pendingFailure: $pendingFailure)
            }
            .listStyle(.insetGrouped)
        }
        .navigationDestination(item: $detailsFile) { file in
            FileDetailsScreen(file: file, episodes: model.fileLabel(file), matchLabel: "Tracks")
        }
        .refreshable {
            await model.refreshFromDownloadClient()
            await model.load()
            await history.load()
        }
        .historyInteractions(selected: $selectedEvent, pendingFailure: $pendingFailure) { (item: HistoryItem) async throws(APIError) -> Void in
            try await history.markFailed(item)
        }
        .navigationTitle(model.album.value?.title ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) { Color.clear.frame(width: 0, height: 0).accessibilityHidden(true) }
            if let album = model.album.value {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button(album.monitored ? "Unmonitor" : "Monitor", systemImage: album.monitored ? "bookmark.fill" : "bookmark") {
                        Task { await run { await model.toggleMonitored() } }
                    }
                    .disabled(!model.canToggleMonitored)
                    Button("Search", systemImage: "magnifyingglass") { search(album) }
                    // Only two more actions, so they sit in the bar rather than a ••• menu.
                    Button("Interactive Search", systemImage: "list.bullet.rectangle") {
                        releaseSearch = ReleaseSearchRequest(AlbumReleaseSearch(
                            client: session.client, album: album, artistName: model.artist?.artistName
                        ))
                    }
                    Button("Refresh & Scan", systemImage: "arrow.clockwise") { refresh(album) }
                }
            }
        }
        .sensoryFeedback(.success, trigger: successTick)
        .sheet(item: $releaseSearch) { InteractiveSearchScreen(search: $0.search) }
        .sheet(item: $editRequest) { request in
            FileEditForm(files: request.files, source: session.client, showsReleaseType: false, showsLanguages: false) { edit in
                await saveFiles(edit, ids: request.files.map(\.id))
            }
        }
        .onChange(of: model.album.value) { _, album in
            if let album { onChange?(album) }
        }
        .pollingDownloads { await model.refreshDownloads() }
        .task {
            if case .idle = model.album {
                await model.load()
                // Opened without its artist, the first poll found no album yet; don't wait 5 s for the status.
                await model.refreshDownloads()
            }
            if case .idle = history.state { await history.load() }
        }
    }

    // MARK: Files

    private var filesSection: some View {
        Section {
            ForEach(model.files) { file in
                fileRow(file)
            }
        } header: {
            HStack {
                Text("Files")
                Spacer()
                if model.files.count > 1 {
                    Button(model.fileSelection.isSelecting ? "Done" : "Select") {
                        withAnimation {
                            if model.fileSelection.isSelecting { model.fileSelection.end() } else { model.fileSelection.isSelecting = true }
                        }
                    }
                    .font(.footnote)
                    .textCase(nil)
                }
            }
        } footer: {
            if model.fileSelection.isSelecting {
                HStack {
                    Text("\(model.fileSelection.ids.count) selected")
                    Spacer()
                    Button("Edit", systemImage: "pencil") {
                        editRequest = FileEditRequest(files: model.files.filter { model.fileSelection.ids.contains($0.id) })
                    }
                    .disabled(model.fileSelection.ids.isEmpty)
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        bulkPrompt = FileDeletePrompt(files: model.files.filter { model.fileSelection.ids.contains($0.id) })
                    }
                    .disabled(model.fileSelection.ids.isEmpty)
                    .fileDeleteConfirmation($bulkPrompt) { ids in Task { await deleteFiles(ids) } }
                }
            }
        }
    }

    @ViewBuilder
    private func fileRow(_ file: MediaFile) -> some View {
        if model.fileSelection.isSelecting {
            Button {
                model.fileSelection.toggle(file.id)
            } label: {
                FileCard(file: file, episodes: model.fileLabel(file), isSelecting: true, isSelected: model.fileSelection.ids.contains(file.id))
            }
            .buttonStyle(.plain)
        } else {
            TrackFileRow(file: file, label: model.fileLabel(file), edit: { editRequest = FileEditRequest(files: [file]) }) { ids in
                Task { await deleteFiles(ids) }
            }
        }
    }

    private func saveFiles(_ edit: FileEdit, ids: [Int]) async -> Bool {
        feedback.tap()
        model.lastActionError = nil
        if await model.updateFiles(ids: ids, edit) {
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

    private func refresh(_ album: Album) {
        let client = session.client
        Task {
            await feedback.command(
                .refresh(album.title),
                start: { () async throws(APIError) -> Int? in try await client.refreshAlbum(id: album.id) },
                status: { id async throws(APIError) in try await client.commandStatus(id: id) }
            )
            await model.load()
        }
    }

    private func isReleased(_ album: Album) -> Bool {
        album.releaseDate.map { $0 <= .now } ?? true
    }

    private func header(_ album: Album) -> some View {
        HStack(alignment: .bottom, spacing: 14) {
            PosterView(source: LidarrCovers.albumCover(album, artist: model.artist, connection: session.connection), width: 120, aspectRatio: 1)
                .shadow(radius: 6)
            VStack(alignment: .leading, spacing: 4) {
                Text(album.title).font(.title2.bold()).lineLimit(3)
                if let name = model.artist?.artistName ?? album.artist?.artistName {
                    Text(name).font(.headline).foregroundStyle(.secondary)
                }
                Text(facts(album)).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                AlbumTrackCount(album: album, isMonitored: album.monitored && (model.artist?.monitored ?? true)).font(.subheadline)
                if let download = model.download {
                    DownloadStatusView(state: download).font(.subheadline)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 4)
    }

    private func facts(_ album: Album) -> String {
        var parts: [String] = []
        if let date = album.releaseDate { parts.append(date.formatted(date: .abbreviated, time: .omitted)) }
        if let type = album.albumType { parts.append(type) }
        if let length = albumDuration(album.duration) { parts.append(length) }
        if let size = album.statistics?.sizeOnDisk, size > 0 { parts.append(size.formatted(.byteCount(style: .file))) }
        return parts.joined(separator: " · ")
    }

    private func search(_ album: Album) {
        let client = session.client
        Task {
            await feedback.search(
                album.title,
                start: { () async throws(APIError) -> Int? in try await client.searchAlbums(ids: [album.id]) },
                status: { id async throws(APIError) in try await client.commandStatus(id: id) }
            )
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
}

struct TrackRow: View {
    let track: Track
    let isMonitored: Bool
    let isReleased: Bool
    /// The album's download; a missing track shows its status icon instead of the red cross.
    var download: DownloadState?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(track.trackNumber ?? track.absoluteTrackNumber.map(String.init) ?? "")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 22, alignment: .trailing)
            Text(track.title ?? "TBA")
                .lineLimit(2)
                .foregroundStyle(isMonitored ? Color.primary : Color.secondary)
            Spacer(minLength: 0)
            if let length = trackDuration(track.duration) {
                Text(length).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            status
        }
    }

    @ViewBuilder
    private var status: some View {
        if track.hasFile {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("Downloaded")
        } else if let download {
            Image(systemName: download.status.symbol).foregroundStyle(download.status.color).accessibilityLabel(download.status.label)
        } else if isMonitored && isReleased {
            Image(systemName: "xmark.circle").foregroundStyle(.red).accessibilityLabel("Missing")
        } else {
            Image(systemName: "circle").foregroundStyle(.tertiary).accessibilityLabel(isReleased ? "Not monitored" : "Not released")
        }
    }
}

/// A track file that opens File Details on tap and confirms its own delete from the long-press menu.
struct TrackFileRow: View {
    let file: MediaFile
    let label: String?
    let edit: () -> Void
    let delete: ([Int]) -> Void
    @State private var prompt: FileDeletePrompt?

    var body: some View {
        NavigationLink {
            FileDetailsScreen(file: file, episodes: label, matchLabel: "Tracks")
        } label: {
            FileCard(file: file, episodes: label)
        }
        .contextMenu {
            FileContextMenu(file: file, edit: edit) { prompt = FileDeletePrompt(files: [file]) }
        }
        .fileDeleteConfirmation($prompt, delete: delete)
    }
}
