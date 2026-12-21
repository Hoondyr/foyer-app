import Core
import LibraryManagerCore
import LibraryManagerUI
import SharedUI
import SonarrCore
import SwiftUI

struct SeriesDetailScreen: View {
    let session: SonarrSession
    let onChange: (Series) -> Void
    let onDelete: () -> Void

    @State private var model: SeriesDetailModel
    @State private var expanded: Set<Int> = []
    @State private var showFullOverview = false
    @State private var confirmDelete = false
    @State private var successTick = 0
    @State private var releaseSearch: ReleaseSearchRequest?
    @State private var fileDetails: FileDetailsRequest?
    @State private var filesScope: FilesScope?
    @State private var renaming: RenameRequest?
    @State private var editing = false
    @State private var profiles: [QualityProfile] = []
    @State private var history: ItemHistoryModel
    @State private var selectedEvent: HistoryItem?
    @State private var pendingFailure: HistoryItem?
    @State private var episodeHistory: EpisodeHistoryRequest?
    /// Parts other services add to this screen (Bazarr's subtitles), made once on first show.
    @State private var addOns: [any SeriesAddOn] = []
    @State private var addOnsMade = false
    @State private var addOnSheet: AddOnSheet?
    @State private var addOnScreen: AddOnScreen?
    @Environment(AppEnvironment.self) private var environment
    @Environment(FeedbackCenter.self) private var feedback
    @Environment(\.dismiss) private var dismiss

    init(seriesID: Int, session: SonarrSession, onChange: @escaping (Series) -> Void, onDelete: @escaping () -> Void) {
        self.session = session
        self.onChange = onChange
        self.onDelete = onDelete
        _model = State(initialValue: SeriesDetailModel(seriesID: seriesID, client: session.client))
        _history = State(initialValue: Self.historyModel(session: session) { (client: SonarrClient) async throws(APIError) -> [SonarrHistoryRecord] in try await client.history(seriesID: seriesID) })
    }

    var body: some View {
        LoadableView(model.series, isEmpty: { _ in false }, emptyTitle: "", retry: { await model.load() }) { series in
            List {
                Section {
                    header(series)
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)

                ForEach(model.seasonOrder, id: \.self) { number in
                    Section {
                        SeasonHeader(
                            number: number,
                            season: series.seasons.first { $0.seasonNumber == number },
                            episodes: model.episodesBySeason[number] ?? [],
                            seriesMonitored: series.monitored,
                            canToggle: model.canToggleSeason(number),
                            isExpanded: expanded.contains(number),
                            downloads: model.downloadSummary(season: number),
                            toggle: { Task { await run { await model.toggleSeason(number) } } },
                            toggleExpanded: { withAnimation { binding(for: number).wrappedValue.toggle() } },
                            search: { searchSeason(number, series: series) },
                            interactiveSearch: {
                                releaseSearch = ReleaseSearchRequest(SeasonReleaseSearch(client: session.client, series: series, season: number))
                            }
                        )
                        .contextMenu {
                            Button("Search Season", systemImage: "magnifyingglass") { searchSeason(number, series: series) }
                            Button("Interactive Search", systemImage: "list.bullet.rectangle") {
                                releaseSearch = ReleaseSearchRequest(SeasonReleaseSearch(client: session.client, series: series, season: number))
                            }
                            Button("Toggle Monitoring", systemImage: "bookmark") {
                                Task { await run { await model.toggleSeason(number) } }
                            }
                            .disabled(!model.canToggleSeason(number))
                            if model.fileSeasons.contains(where: { $0.seasonNumber == number }) {
                                Button("Season Files", systemImage: "folder") { filesScope = FilesScope(season: number) }
                            }
                            ForEach(addOns.indices, id: \.self) { index in
                                Button("Season \(addOns[index].title)", systemImage: addOns[index].systemImage) {
                                    addOnScreen = AddOnScreen(index: index, season: number)
                                }
                            }
                        }

                        if expanded.contains(number) {
                            ForEach(model.episodesBySeason[number] ?? []) { episode in
                                EpisodeRow(
                                    episode: episode,
                                    file: episode.episodeFileId.flatMap { model.files[$0] },
                                    download: model.downloads[episode.id],
                                    isEffectivelyMonitored: model.isEffectivelyMonitored(episode),
                                    canToggle: model.canToggleEpisode(episode.id),
                                    toggle: { Task { await run { await model.toggleEpisode(episode.id) } } },
                                    tags: addOns.flatMap { $0.tags(forEpisode: episode.id) }
                                )
                                .contextMenu {
                                    Button(episode.monitored ? "Unmonitor" : "Monitor", systemImage: "bookmark") {
                                        Task { await run { await model.toggleEpisode(episode.id) } }
                                    }
                                    .disabled(!model.canToggleEpisode(episode.id))
                                    Button("Search", systemImage: "magnifyingglass") {
                                        startSearch(episodeCode(episode)) { () async throws(APIError) -> Int? in try await session.client.searchEpisodes(ids: [episode.id]) }
                                    }
                                    Button("Interactive Search", systemImage: "list.bullet.rectangle") {
                                        releaseSearch = ReleaseSearchRequest(EpisodeReleaseSearch(client: session.client, series: series, episode: episode))
                                    }
                                    Button("History", systemImage: "clock.arrow.circlepath") {
                                        let episodeID = episode.id
                                        episodeHistory = EpisodeHistoryRequest(
                                            id: episodeID,
                                            title: episodeCode(episode),
                                            model: Self.historyModel(session: session) { (client: SonarrClient) async throws(APIError) -> [SonarrHistoryRecord] in try await client.history(episodeID: episodeID) }
                                        )
                                    }
                                    if let fileID = episode.episodeFileId, let file = model.files[fileID] {
                                        Button("File Details", systemImage: "doc.text.magnifyingglass") {
                                            fileDetails = FileDetailsRequest(file: file, episodes: FileText.episodes(model.episodeNumbers(forFile: fileID)))
                                        }
                                    }
                                    ForEach(addOns.indices, id: \.self) { index in
                                        Button(addOns[index].title, systemImage: addOns[index].systemImage) {
                                            addOnSheet = AddOnSheet(index: index, episodeID: episode.id, title: episodeCode(episode))
                                        }
                                    }
                                }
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
            for addOn in addOns { await addOn.load() }
        }
        .historyInteractions(selected: $selectedEvent, pendingFailure: $pendingFailure) { (item: HistoryItem) async throws(APIError) -> Void in
            try await history.markFailed(item)
        }
        // A grab marked as failed in the episode's history also shows in the series' History section.
        .sheet(item: $episodeHistory, onDismiss: { Task { await history.load() } }) { request in
            NavigationStack {
                ItemHistoryScreen(title: request.title, scope: .series, model: request.model)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { episodeHistory = nil } }
                    }
            }
            .feedbackBanner()
        }
        .navigationTitle(model.series.value?.title ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // The header shows the full name, so the bar shows none.
            // The title stays set for the back button's history menu.
            ToolbarItem(placement: .principal) { Color.clear.frame(width: 0, height: 0).accessibilityHidden(true) }
            if let series = model.series.value {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button(series.monitored ? "Unmonitor" : "Monitor", systemImage: series.monitored ? "bookmark.fill" : "bookmark") {
                        Task { await run { await model.toggleSeriesMonitored() } }
                    }
                    Button("Search Monitored", systemImage: "magnifyingglass") {
                        startSearch(series.title) { () async throws(APIError) -> Int? in try await session.client.searchSeries(id: series.id) }
                    }
                    MoreMenu {
                        Button("Refresh & Scan", systemImage: "arrow.clockwise") { refreshAndScan(series) }
                        Button("Edit", systemImage: "pencil") { editing = true }
                        ForEach(addOns.indices, id: \.self) { index in
                            Button(addOns[index].title, systemImage: addOns[index].systemImage) {
                                addOnScreen = AddOnScreen(index: index, season: nil)
                            }
                        }
                        if model.fileCount > 0 {
                            Button("Files", systemImage: "folder") { filesScope = FilesScope(season: nil) }
                            Button("Rename Files", systemImage: "pencil.and.list.clipboard") {
                                let client = session.client
                                renaming = RenameRequest { () async throws(APIError) -> [RenamePreview] in try await client.renamePreview(seriesID: series.id) }
                            }
                        }
                        Button("Delete", systemImage: "trash", role: .destructive) { confirmDelete = true }
                    }
                    // Hung on the menu, so the question points at it rather than the top of the screen.
                    .confirmationDialog("Delete \(model.series.value?.title ?? "series")?", isPresented: $confirmDelete, titleVisibility: .visible) {
                        Button("Delete", role: .destructive) { Task { await delete(files: false) } }
                        Button("Delete and Remove Files", role: .destructive) { Task { await delete(files: true) } }
                    }
                }
            }
        }
        .sensoryFeedback(.success, trigger: successTick)
        .sheet(item: $releaseSearch) { InteractiveSearchScreen(search: $0.search) }
        .sheet(isPresented: $editing) {
            if let series = model.series.value {
                SeriesEditForm(series: series, client: session.client) { draft, moveFiles in
                    await saveEdit(draft, moveFiles: moveFiles, title: series.title)
                }
            }
        }
        .sheet(item: $renaming) { request in
            RenameFilesSheet(model: request.model) { ids in
                if let series = model.series.value { renameFiles(ids, series: series) }
            }
        }
        .navigationDestination(item: $filesScope) { scope in
            SeriesFilesScreen(model: model, season: scope.season)
        }
        .navigationDestination(item: $addOnScreen) { request in
            if addOns.indices.contains(request.index) { addOns[request.index].seriesScreen(season: request.season) }
        }
        .sheet(item: $addOnSheet) { request in
            if addOns.indices.contains(request.index) { addOns[request.index].episodeSheet(episodeID: request.episodeID, title: request.title) }
        }
        // Add-ons load next to the series, never before it: a slow or unreachable Bazarr
        // leaves the screen as it is, without tags.
        .task {
            if !addOnsMade {
                addOnsMade = true
                addOns = environment.addOns(for: session.instance).compactMap {
                    $0.module.seriesAddOn(seriesID: model.seriesID, instance: $0.instance, context: environment.context)
                }
            }
            for addOn in addOns { await addOn.load() }
        }
        .sheet(item: $fileDetails) { request in
            NavigationStack {
                FileDetailsScreen(file: request.file, episodes: request.episodes)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { fileDetails = nil } }
                    }
            }
        }
        .onChange(of: model.series.value) { _, series in
            if let series { onChange(series) }
        }
        .pollingDownloads { await model.refreshDownloads() }
        .task {
            if case .idle = model.series {
                await model.load()
                if let newest = model.seasonOrder.first { expanded = [newest] }
            }
            // On its own check, so a history load cut short by leaving the screen runs again on return.
            if case .idle = history.state { await history.load() }
            // Names the profile in the header chip; the chip stays hidden if this fails.
            if profiles.isEmpty { profiles = (try? await session.client.qualityProfiles()) ?? [] }
        }
    }

    /// A history model for this series or one of its episodes, from `fetch`.
    private static func historyModel(
        session: SonarrSession,
        _ fetch: @escaping @Sendable (SonarrClient) async throws(APIError) -> [SonarrHistoryRecord]
    ) -> ItemHistoryModel {
        let client = session.client
        let instance = session.instance
        return ItemHistoryModel(
            load: { () async throws(APIError) -> [HistoryItem] in SonarrHistory.items(try await fetch(client), instance: instance) },
            markFailed: { (item: HistoryItem) async throws(APIError) -> Void in try await client.markHistoryFailed(id: item.serverID) }
        )
    }

    private func header(_ series: Series) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack(alignment: .bottomLeading) {
                BackdropView(source: CoverImages.source(series.images, type: .fanart, connection: session.connection), height: 220)
                    .overlay(LinearGradient(colors: [.black.opacity(0.2), .black.opacity(0.35), .black.opacity(0.85)], startPoint: .top, endPoint: .bottom))
                HStack(alignment: .bottom, spacing: 14) {
                    PosterView(source: CoverImages.source(series.images, type: .poster, connection: session.connection), width: 96)
                        .shadow(radius: 6)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(series.title).font(.title2.bold()).lineLimit(2)
                        Text(facts(series)).font(.subheadline).lineLimit(2)
                        if let profile = QualityProfile.name(of: series.qualityProfileId, in: profiles) {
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

            if let overview = series.overview, !overview.isEmpty {
                Text(overview)
                    .font(.callout)
                    .lineLimit(showFullOverview ? nil : 4)
                    .onTapGesture { withAnimation { showFullOverview.toggle() } }
                    .padding(.horizontal, 4)
            }
        }
        .padding(.vertical, 8)
    }

    private func facts(_ series: Series) -> String {
        var parts: [String] = []
        if let year = series.year { parts.append(String(year)) }
        parts.append(series.status.label)
        if let network = series.network { parts.append(network) }
        if let size = series.statistics?.sizeOnDisk, size > 0 { parts.append(size.formatted(.byteCount(style: .file))) }
        return parts.joined(separator: " · ")
    }

    private func binding(for season: Int) -> Binding<Bool> {
        Binding(
            get: { expanded.contains(season) },
            set: { isExpanded in if isExpanded { expanded.insert(season) } else { expanded.remove(season) } }
        )
    }

    /// Starts a server search and follows it in the feedback banner.
    private func startSearch(_ label: String, _ start: @escaping () async throws(APIError) -> Int?) {
        let client = session.client
        Task {
            await feedback.search(label, start: start, status: { id async throws(APIError) in try await client.commandStatus(id: id) })
        }
    }

    private func saveEdit(_ draft: SeriesEditDraft, moveFiles: Bool, title: String) async -> Bool {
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

    /// RefreshSeries rescans the disk too; the banner follows it and the screen reloads when it ends.
    private func refreshAndScan(_ series: Series) {
        let client = session.client
        Task {
            await feedback.command(
                .refresh(series.title),
                start: { () async throws(APIError) -> Int? in try await client.refreshSeries(id: series.id) },
                status: { id async throws(APIError) in try await client.commandStatus(id: id) }
            )
            await model.load()
        }
    }

    private func renameFiles(_ ids: [Int], series: Series) {
        let client = session.client
        Task {
            await feedback.command(
                .rename(series.title),
                start: { () async throws(APIError) -> Int? in try await client.renameFiles(seriesID: series.id, fileIDs: ids) },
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

    private func searchSeason(_ number: Int, series: Series) {
        startSearch(number == 0 ? "Specials" : "Season \(number)") { () async throws(APIError) -> Int? in
            try await session.client.searchSeason(seriesID: series.id, season: number)
        }
    }

    private func episodeCode(_ episode: Episode) -> String {
        String(format: "S%02dE%02d", episode.seasonNumber, episode.episodeNumber)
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

private struct EpisodeHistoryRequest: Identifiable {
    let id: Int
    let title: String
    let model: ItemHistoryModel
}

private struct AddOnSheet: Identifiable {
    let index: Int
    let episodeID: Int
    let title: String
    var id: String { "\(index)-\(episodeID)" }
}

private struct AddOnScreen: Hashable {
    let index: Int
    let season: Int?
}

private struct FilesScope: Identifiable, Hashable {
    /// Nil shows every season.
    let season: Int?
    var id: Int { season ?? -1 }
}

private struct FileDetailsRequest: Identifiable {
    let file: EpisodeFile
    let episodes: String?
    var id: Int { file.id }
}

private struct SeasonHeader: View {
    let number: Int
    let season: Season?
    let episodes: [Episode]
    let seriesMonitored: Bool
    let canToggle: Bool
    let isExpanded: Bool
    var downloads: (downloading: Int, queued: Int) = (0, 0)
    let toggle: () -> Void
    let toggleExpanded: () -> Void
    let search: () -> Void
    let interactiveSearch: () -> Void

    private var isEffectivelyMonitored: Bool {
        MonitorRules.isEffectivelyMonitored(series: seriesMonitored, season: season?.monitored, episode: nil)
    }

    private var counts: (files: Int, total: Int) {
        if let stats = season?.statistics { return (stats.episodeFileCount, stats.episodeCount) }
        let aired = episodes.filter { ($0.airDateUtc ?? .distantFuture) <= .now }
        return (aired.filter(\.hasFile).count, aired.count)
    }

    /// "· 1 downloading", or "· 3 queued" when nothing in the season is downloading.
    private var queueText: Text {
        if downloads.downloading > 0 {
            return Text(" · \(downloads.downloading) downloading").foregroundStyle(ActivityStatus.downloading.color)
        }
        if downloads.queued > 0 { return Text(" · \(downloads.queued) queued") }
        return Text("")
    }

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(number == 0 ? "Specials" : "Season \(number)").font(.headline)
                    .foregroundStyle(isEffectivelyMonitored ? Color.primary : Color.secondary)
                (Text("\(counts.files) of \(counts.total) episodes") + queueText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(perform: toggleExpanded)
            HStack(spacing: 18) {
                Button("Search Season", systemImage: "magnifyingglass", action: search)
                Button("Interactive Search", systemImage: "list.bullet.rectangle", action: interactiveSearch)
                if let season {
                    Button(season.monitored ? "Unmonitor season" : "Monitor season", systemImage: season.monitored ? "bookmark.fill" : "bookmark.slash", action: toggle)
                        .foregroundStyle(isEffectivelyMonitored ? Color.orange : Color.secondary)
                        .disabled(!canToggle)
                }
                Button(isExpanded ? "Collapse" : "Expand", systemImage: "chevron.down", action: toggleExpanded)
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isExpanded ? 0 : -90))
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .font(.body)
        }
    }
}

struct EpisodeRow: View {
    let episode: Episode
    let file: EpisodeFile?
    /// The episode's place in the queue, shown in place of Missing (or Unaired) while it is there.
    var download: DownloadState?
    var isEffectivelyMonitored = true
    var canToggle = true
    var toggle: (() -> Void)?
    /// Tags from add-ons, such as Bazarr's subtitle languages.
    var tags: [EpisodeTagView.Tag] = []

    private enum FileState {
        case downloaded(String), queue(DownloadState), missing, unaired, unmonitored
    }

    private var state: FileState {
        if episode.hasFile {
            let detail = file.map { "\($0.qualityName) · \($0.size.formatted(.byteCount(style: .file)))" } ?? "Downloaded"
            return .downloaded(detail)
        }
        if let download { return .queue(download) }
        guard let airDate = episode.airDateUtc, airDate <= .now else { return .unaired }
        return isEffectivelyMonitored ? .missing : .unmonitored
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(episode.episodeNumber)")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 22, alignment: .trailing)
            VStack(alignment: .leading, spacing: 3) {
                Text(episode.title ?? "TBA").lineLimit(2)
                    .foregroundStyle(isEffectivelyMonitored ? Color.primary : Color.secondary)
                // One flowing line, so a long quality wraps under the date instead of beside it.
                detailLine
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                if case let .queue(download) = state, download.showsProgress {
                    DownloadProgressBar(state: download)
                        .padding(.vertical, 2)
                }
                if !tags.isEmpty {
                    EpisodeTagView(tags: tags)
                }
            }
            Spacer(minLength: 0)
            // A real button, like the season header's, so tapping the bookmark toggles it.
            Button(episode.monitored ? "Unmonitor episode" : "Monitor episode",
                   systemImage: episode.monitored ? "bookmark.fill" : "bookmark.slash") { toggle?() }
                .labelStyle(.iconOnly)
                .font(.subheadline)
                .foregroundStyle(isEffectivelyMonitored ? Color.orange : Color.secondary)
                .buttonStyle(.borderless)
                .disabled(toggle == nil || !canToggle)
        }
        .accessibilityElement(children: .contain)
    }

    private var detailLine: Text {
        let date = episode.airDateUtc.map { Text($0, format: .dateTime.day().month().year()) + Text("  ") } ?? Text("")
        return date + statusText
    }

    private var statusText: Text {
        switch state {
        case let .downloaded(detail): Text(detail).foregroundStyle(.green)
        case let .queue(download): download.statusText
        case .missing: Text("Missing").foregroundStyle(.red)
        case .unaired: Text("Unaired").foregroundStyle(.secondary)
        case .unmonitored: Text("Unmonitored").foregroundStyle(.tertiary)
        }
    }
}

extension SeriesStatus {
    var label: String {
        switch self {
        case .continuing: "Continuing"
        case .ended: "Ended"
        case .upcoming: "Upcoming"
        case .deleted: "Deleted"
        case .unknown: "Unknown"
        }
    }
}
