import Core
import LibraryManagerCore
import LibraryManagerUI
import LidarrCore
import SharedUI
import SwiftUI

/// One artist: header, albums grouped by type, and history.
struct ArtistDetailScreen: View {
    let session: LidarrSession
    let onChange: (Artist) -> Void
    let onDelete: () -> Void

    @State private var model: ArtistDetailModel
    @State private var showFullOverview = false
    @State private var confirmDelete = false
    @State private var successTick = 0
    @State private var editing = false
    @State private var profiles: [QualityProfile] = []
    @State private var history: ItemHistoryModel
    @State private var selectedEvent: HistoryItem?
    @State private var pendingFailure: HistoryItem?
    @State private var releaseSearch: ReleaseSearchRequest?
    @State private var renaming: RenameRequest?
    @State private var showFiles = false
    @Environment(FeedbackCenter.self) private var feedback
    @Environment(\.dismiss) private var dismiss

    init(artistID: Int, session: LidarrSession, onChange: @escaping (Artist) -> Void, onDelete: @escaping () -> Void) {
        self.session = session
        self.onChange = onChange
        self.onDelete = onDelete
        _model = State(initialValue: ArtistDetailModel(artistID: artistID, client: session.client))
        let client = session.client
        let instance = session.instance
        _history = State(initialValue: ItemHistoryModel(
            load: { () async throws(APIError) -> [HistoryItem] in
                LidarrHistory.items(try await client.history(artistID: artistID, albumID: nil), instance: instance)
            },
            markFailed: { (item: HistoryItem) async throws(APIError) -> Void in try await client.markHistoryFailed(id: item.serverID) }
        ))
    }

    var body: some View {
        LoadableView(model.artist, isEmpty: { _ in false }, emptyTitle: "", retry: { await model.load() }) { artist in
            List {
                Section {
                    header(artist)
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)

                if model.albums.isEmpty {
                    Section {
                        Text("No albums yet. Lidarr adds them when it refreshes the artist.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }

                ForEach(model.groups, id: \.self) { group in
                    Section(group.title) {
                        ForEach(model.albumsByGroup[group] ?? []) { album in
                            NavigationLink(value: AlbumRoute(server: session.id, id: album.id, artist: artist)) {
                                AlbumRow(
                                    album: album,
                                    artist: artist,
                                    connection: session.connection,
                                    download: model.downloads[album.id],
                                    isEffectivelyMonitored: model.isEffectivelyMonitored(album),
                                    canToggle: model.canToggleAlbum(album.id),
                                    toggle: { Task { await run { await model.toggleAlbumMonitored(album.id) } } }
                                )
                            }
                            .contextMenu {
                                Button("Search", systemImage: "magnifyingglass") { searchAlbum(album) }
                                Button("Interactive Search", systemImage: "list.bullet.rectangle") {
                                    releaseSearch = ReleaseSearchRequest(AlbumReleaseSearch(client: session.client, album: album, artistName: artist.artistName))
                                }
                                Button(album.monitored ? "Unmonitor" : "Monitor", systemImage: album.monitored ? "bookmark.slash" : "bookmark") {
                                    Task { await run { await model.toggleAlbumMonitored(album.id) } }
                                }
                                .disabled(!model.canToggleAlbum(album.id))
                            }
                        }
                    }
                }

                HistorySection(model: history, scope: .series, allTitle: "History", selected: $selectedEvent, pendingFailure: $pendingFailure)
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
        // Declared here rather than on the list, so a change made on the album screen
        // (monitoring, a refresh) reaches this screen's rows without a reload.
        .navigationDestination(for: AlbumRoute.self) { route in
            AlbumDetailScreen(albumID: route.id, session: session, artist: route.artist) { model.replace($0) }
        }
        .navigationTitle(model.artist.value?.artistName ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // The header shows the full name, so the bar shows none, as on the series screen.
            ToolbarItem(placement: .principal) { Color.clear.frame(width: 0, height: 0).accessibilityHidden(true) }
            if let artist = model.artist.value {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button(artist.monitored ? "Unmonitor" : "Monitor", systemImage: artist.monitored ? "bookmark.fill" : "bookmark") {
                        Task { await run { await model.toggleArtistMonitored() } }
                    }
                    Button("Search Monitored", systemImage: "magnifyingglass") {
                        startSearch(artist.artistName) { () async throws(APIError) -> Int? in try await session.client.searchArtist(id: artist.id) }
                    }
                    MoreMenu {
                        Button("Refresh & Scan", systemImage: "arrow.clockwise") { refreshAndScan(artist) }
                        Button("Edit", systemImage: "pencil") { editing = true }
                        if (artist.statistics?.trackFileCount ?? 0) > 0 {
                            Button("Files", systemImage: "folder") { showFiles = true }
                            Button("Rename Files", systemImage: "pencil.and.list.clipboard") {
                                let client = session.client
                                renaming = RenameRequest { () async throws(APIError) -> [RenamePreview] in try await client.renamePreviews(artistID: artist.id) }
                            }
                        }
                        Button("Delete", systemImage: "trash", role: .destructive) { confirmDelete = true }
                    }
                    // Hung on the menu, so the question points at it rather than the top of the screen.
                    .confirmationDialog("Delete \(model.artist.value?.artistName ?? "artist")?", isPresented: $confirmDelete, titleVisibility: .visible) {
                        Button("Delete", role: .destructive) { Task { await delete(files: false) } }
                        Button("Delete and Remove Files", role: .destructive) { Task { await delete(files: true) } }
                    }
                }
            }
        }
        .navigationDestination(isPresented: $showFiles) {
            ArtistFilesScreen(artistID: model.artistID, session: session, title: model.artist.value?.artistName ?? "Files") {
                Task { await model.load() }
            }
        }
        .sheet(item: $releaseSearch) { InteractiveSearchScreen(search: $0.search) }
        .sheet(item: $renaming) { request in
            RenameFilesSheet(model: request.model) { ids in
                if let artist = model.artist.value { renameFiles(ids, artist: artist) }
            }
        }
        .sensoryFeedback(.success, trigger: successTick)
        .sheet(isPresented: $editing) {
            if let artist = model.artist.value {
                ArtistEditForm(artist: artist, client: session.client) { draft, moveFiles in
                    await saveEdit(draft, moveFiles: moveFiles, title: artist.artistName)
                }
            }
        }
        .onChange(of: model.artist.value) { _, artist in
            if let artist { onChange(artist) }
        }
        .pollingDownloads { await model.refreshDownloads() }
        .task {
            if case .idle = model.artist { await model.load() }
            // On its own check, so a history load cut short by leaving the screen runs again on return.
            if case .idle = history.state { await history.load() }
            // Names the profile in the header chip; the chip stays hidden if this fails.
            if profiles.isEmpty { profiles = (try? await session.client.qualityProfiles()) ?? [] }
        }
    }

    private func header(_ artist: Artist) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack(alignment: .bottomLeading) {
                backdrop(artist)
                    .overlay(LinearGradient(colors: [.black.opacity(0.2), .black.opacity(0.35), .black.opacity(0.85)], startPoint: .top, endPoint: .bottom))
                HStack(alignment: .bottom, spacing: 14) {
                    PosterView(source: LidarrCovers.artistPoster(artist, connection: session.connection), width: 96)
                        .shadow(radius: 6)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(artist.artistName).font(.title2.bold()).lineLimit(2)
                        Text(facts(artist)).font(.subheadline).lineLimit(2)
                        if let profile = QualityProfile.name(of: artist.qualityProfileId, in: profiles) {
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

            if let overview = artist.overview, !overview.isEmpty {
                Text(overview)
                    .font(.callout)
                    .lineLimit(showFullOverview ? nil : 4)
                    .onTapGesture { withAnimation { showFullOverview.toggle() } }
                    .padding(.horizontal, 4)
            }
        }
        .padding(.vertical, 8)
    }

    /// Lidarr's background, or else the Deezer picture or newest album cover, blurred so a square picture can fill the header.
    @ViewBuilder private func backdrop(_ artist: Artist) -> some View {
        if let fanart = LidarrCovers.artistBackdrop(artist, connection: session.connection) {
            BackdropView(source: fanart, height: 220)
        } else {
            BackdropView(source: LidarrCovers.artistBackdropFallback(artist, connection: session.connection), height: 220)
                .blur(radius: 24, opaque: true)
                .clipped()
        }
    }

    private func facts(_ artist: Artist) -> String {
        var parts: [String] = [artist.status.label]
        if let count = artist.statistics?.albumCount, count > 0 { parts.append(count == 1 ? "1 album" : "\(count) albums") }
        if let size = artist.statistics?.sizeOnDisk, size > 0 { parts.append(size.formatted(.byteCount(style: .file))) }
        return parts.joined(separator: " · ")
    }

    private func searchAlbum(_ album: Album) {
        startSearch(album.title) { () async throws(APIError) -> Int? in try await session.client.searchAlbums(ids: [album.id]) }
    }

    /// Starts a server search and follows it in the feedback banner.
    private func startSearch(_ label: String, _ start: @escaping () async throws(APIError) -> Int?) {
        let client = session.client
        Task {
            await feedback.search(label, start: start, status: { id async throws(APIError) in try await client.commandStatus(id: id) })
        }
    }

    /// The banner follows the rename and the screen reloads when it ends.
    private func renameFiles(_ ids: [Int], artist: Artist) {
        let client = session.client
        Task {
            await feedback.command(
                .rename(artist.artistName),
                start: { () async throws(APIError) -> Int? in try await client.renameFiles(artistID: artist.id, fileIDs: ids) },
                status: { id async throws(APIError) in try await client.commandStatus(id: id) }
            )
            await model.load()
        }
    }

    /// RefreshArtist rescans the disk too; the banner follows it and the screen reloads when it ends.
    private func refreshAndScan(_ artist: Artist) {
        let client = session.client
        Task {
            await feedback.command(
                .refresh(artist.artistName),
                start: { () async throws(APIError) -> Int? in try await client.refreshArtist(id: artist.id) },
                status: { id async throws(APIError) in try await client.commandStatus(id: id) }
            )
            await model.load()
        }
    }

    private func saveEdit(_ draft: ArtistEditDraft, moveFiles: Bool, title: String) async -> Bool {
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
        if await model.delete(deleteFiles: files, addImportListExclusion: false) {
            onDelete()
            dismiss()
        } else if let error = model.lastActionError {
            model.lastActionError = nil
            if error != .cancelled { feedback.fail(error) }
        }
    }
}

/// An album in the artist's list: cover, title, year, have/total and its monitor toggle.
struct AlbumRow: View {
    let album: Album
    var artist: Artist?
    let connection: Connection
    /// The album's place in the queue, shown under its track count.
    var download: DownloadState?
    var isEffectivelyMonitored = true
    var canToggle = true
    var toggle: (() -> Void)?

    private var detail: String {
        var parts: [String] = []
        if let date = album.releaseDate { parts.append(date.formatted(.dateTime.year())) }
        if !album.secondaryTypes.isEmpty { parts.append(album.secondaryTypes.joined(separator: ", ")) }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 12) {
            PosterView(source: LidarrCovers.albumCover(album, artist: artist, connection: connection), width: 48, aspectRatio: 1)
            VStack(alignment: .leading, spacing: 3) {
                Text(album.title)
                    .lineLimit(2)
                    .foregroundStyle(isEffectivelyMonitored ? Color.primary : Color.secondary)
                if !detail.isEmpty {
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                AlbumTrackCount(album: album, isMonitored: isEffectivelyMonitored)
                    .font(.caption)
                if let download {
                    DownloadStatusView(state: download).font(.caption)
                }
            }
            Spacer(minLength: 0)
            Button(album.monitored ? "Unmonitor album" : "Monitor album",
                   systemImage: album.monitored ? "bookmark.fill" : "bookmark.slash") { toggle?() }
                .labelStyle(.iconOnly)
                .font(.subheadline)
                .foregroundStyle(isEffectivelyMonitored ? Color.orange : Color.secondary)
                .buttonStyle(.borderless)
                .disabled(toggle == nil || !canToggle)
        }
    }
}

/// "10 of 12 tracks", green when complete and red when monitored tracks are missing, as in Lidarr.
struct AlbumTrackCount: View {
    let album: Album
    let isMonitored: Bool

    var body: some View {
        if let stats = album.statistics, stats.totalTrackCount > 0 || stats.trackCount > 0 {
            let total = stats.trackCount > 0 ? stats.trackCount : stats.totalTrackCount
            Text("\(stats.trackFileCount) of \(total) tracks")
                .foregroundStyle(color(stats))
                .monospacedDigit()
        }
    }

    private func color(_ stats: AlbumStatistics) -> Color {
        if stats.isComplete { return .green }
        if album.releaseDate.map({ $0 > .now }) ?? false { return .secondary }
        return isMonitored && stats.trackCount > 0 ? .red : .secondary
    }
}

extension ArtistStatus {
    var label: String {
        switch self {
        case .continuing: "Continuing"
        case .ended: "Ended"
        case .unknown: "Unknown"
        }
    }
}
