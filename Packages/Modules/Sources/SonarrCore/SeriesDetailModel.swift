import Core
import Foundation
import LibraryManagerCore
import Observation

@MainActor
@Observable
public final class SeriesDetailModel {
    public private(set) var series: Loadable<Series> = .idle
    public private(set) var episodesBySeason: [Int: [Episode]] = [:]
    public private(set) var files: [Int: EpisodeFile] = [:]
    /// Queue state by episode id, kept fresh by `refreshDownloads()` while the screen is open.
    public private(set) var downloads: [Int: DownloadState] = [:]
    public var lastActionError: APIError?
    public var selection = FileSelection()

    @ObservationIgnored public let seriesID: Int
    @ObservationIgnored public let client: any SonarrServicing
    @ObservationIgnored private let writes = SerialQueue()

    public init(seriesID: Int, client: any SonarrServicing) {
        self.seriesID = seriesID
        self.client = client
    }

    /// Newest season first, specials (season 0) last.
    public var seasonOrder: [Int] {
        let numbers = Set((series.value?.seasons.map(\.seasonNumber) ?? []) + episodesBySeason.keys)
        return numbers.sorted { lhs, rhs in
            if lhs == 0 { return false }
            if rhs == 0 { return true }
            return lhs > rhs
        }
    }

    public func canToggleSeason(_ number: Int) -> Bool {
        guard let series = series.value, let season = series.seasons.first(where: { $0.seasonNumber == number }) else { return false }
        return MonitorRules.canToggle(monitored: season.monitored, seriesMonitored: series.monitored)
    }

    public func canToggleEpisode(_ id: Int) -> Bool {
        guard let series = series.value, let (season, index) = locate(id), let episode = episodesBySeason[season]?[index] else { return false }
        return MonitorRules.canToggle(monitored: episode.monitored, seriesMonitored: series.monitored)
    }

    /// False when the episode or any parent is unmonitored; the screen greys these out.
    public func isEffectivelyMonitored(_ episode: Episode) -> Bool {
        guard let series = series.value else { return episode.monitored }
        let season = series.seasons.first { $0.seasonNumber == episode.seasonNumber }?.monitored
        return MonitorRules.isEffectivelyMonitored(series: series.monitored, season: season, episode: episode.monitored)
    }

    public func load() async {
        let previous = series.value
        series = .loading(previous: previous)
        do {
            async let seriesTask = client.series(id: seriesID)
            async let episodesTask = client.episodes(seriesID: seriesID)
            async let filesTask = client.episodeFiles(seriesID: seriesID)
            let (loaded, episodes, episodeFiles) = try await (seriesTask, episodesTask, filesTask)
            episodesBySeason = Dictionary(grouping: episodes, by: \.seasonNumber).mapValues { $0.sorted { $0.episodeNumber < $1.episodeNumber } }
            files = Dictionary(episodeFiles.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            series = .loaded(loaded)
            selection.prune(to: Set(files.keys))
            if files.isEmpty { selection.end() }
        } catch let error as APIError {
            series = error == .cancelled || Task.isCancelled ? .restoring(previous) : .failed(error, previous: previous)
        } catch {
            series = Task.isCancelled || error is CancellationError
                ? .restoring(previous) : .failed(.unreachable(error.localizedDescription), previous: previous)
        }
    }

    /// Asks the server what of this series is downloading. A failed ask keeps what was known, quietly,
    /// since the screen polls it. When an episode leaves the queue, the series reloads once to show its file.
    public func refreshDownloads() async {
        let records: [SonarrQueueRecord]
        do { records = try await client.queueDetails(seriesID: seriesID) } catch { return }
        let next = DownloadState.byID(records, id: { $0.episodeId ?? $0.episode?.id }) {
            downloadState(status: $0.status, trackedDownloadState: $0.trackedDownloadState, size: $0.size, sizeleft: $0.sizeleft, timeleft: $0.timeleft)
        }
        let left = !Set(downloads.keys).subtracting(next.keys).isEmpty
        // Keep the old state until the reload lands, so a cut-short or failed reload is tried again next poll.
        if left {
            await load()
            if Task.isCancelled { return }
            if case .failed = series { return }
        }
        downloads = next
    }

    /// Pull to refresh: has the server check its download clients now (the web UI's Queue refresh),
    /// then reads this screen's queue, so the status is current rather than up to a minute old.
    public func refreshFromDownloadClient() async {
        let client = client
        await refreshDownloadClients(
            start: { () async throws(APIError) -> Int? in try await client.refreshMonitoredDownloads() },
            status: { id async throws(APIError) in try await client.commandStatus(id: id) }
        )
        await refreshDownloads()
    }

    /// How many of a season's episodes are downloading, and how many wait in the queue otherwise.
    public func downloadSummary(season: Int) -> (downloading: Int, queued: Int) {
        let states = (episodesBySeason[season] ?? []).compactMap { downloads[$0.id] }
        let downloading = states.filter { $0.status == .downloading }.count
        return (downloading, states.count - downloading)
    }

    public func toggleSeriesMonitored() async {
        await writes.run { await self.performToggleSeriesMonitored() }
    }

    private func performToggleSeriesMonitored() async {
        guard let current = series.value else { return }
        let target = !current.monitored
        series = .loaded(with(current) { $0.monitored = target })
        do {
            try await client.setSeriesMonitored(id: seriesID, target)
        } catch {
            series = .loaded(current)
            lastActionError = error
        }
    }

    public func toggleSeason(_ number: Int) async {
        await writes.run { await self.performToggleSeason(number) }
    }

    private func performToggleSeason(_ number: Int) async {
        guard canToggleSeason(number) else { return }
        guard let current = series.value, let season = current.seasons.first(where: { $0.seasonNumber == number }) else { return }
        let target = !season.monitored
        let previousEpisodes = episodesBySeason[number]
        series = .loaded(with(current) { series in
            if let index = series.seasons.firstIndex(where: { $0.seasonNumber == number }) {
                series.seasons[index].monitored = target
            }
        })
        episodesBySeason[number] = previousEpisodes?.map { with($0) { $0.monitored = target } }
        do {
            try await client.setSeasonMonitored(seriesID: seriesID, season: number, target)
        } catch {
            series = .loaded(current)
            episodesBySeason[number] = previousEpisodes
            lastActionError = error
        }
    }

    public func toggleEpisode(_ id: Int) async {
        await writes.run { await self.performToggleEpisode(id) }
    }

    private func performToggleEpisode(_ id: Int) async {
        guard canToggleEpisode(id) else { return }
        guard let (season, index) = locate(id), let episode = episodesBySeason[season]?[index] else { return }
        let target = !episode.monitored
        episodesBySeason[season]?[index].monitored = target
        do {
            try await client.setEpisodesMonitored(ids: [id], target)
        } catch {
            episodesBySeason[season]?[index].monitored = episode.monitored
            lastActionError = error
        }
    }

    public func searchMonitored() async {
        do { try await client.searchSeries(id: seriesID) } catch { lastActionError = error }
    }

    public func searchSeason(_ number: Int) async {
        do { try await client.searchSeason(seriesID: seriesID, season: number) } catch { lastActionError = error }
    }

    public func searchEpisode(_ id: Int) async {
        do { try await client.searchEpisodes(ids: [id]) } catch { lastActionError = error }
    }

    public func delete(deleteFiles: Bool) async -> Bool {
        do {
            try await client.deleteSeries(id: seriesID, deleteFiles: deleteFiles)
            return true
        } catch {
            lastActionError = error
            return false
        }
    }

    // MARK: Files

    public var fileCount: Int { files.count }
    public var filesSize: Int64 { files.values.reduce(0) { $0 + $1.size } }

    /// Episode numbers a file covers, sorted.
    public func episodeNumbers(forFile id: Int) -> [Int] {
        episodesBySeason.values.joined().filter { $0.episodeFileId == id }.map(\.episodeNumber).sorted()
    }

    /// Files grouped by season: newest first, specials last.
    public var fileSeasons: [SeasonFiles] {
        var seasonOfFile: [Int: Int] = [:]
        var firstEpisode: [Int: Int] = [:]
        for episode in episodesBySeason.values.joined() {
            guard let fileID = episode.episodeFileId else { continue }
            seasonOfFile[fileID] = seasonOfFile[fileID] ?? episode.seasonNumber
            firstEpisode[fileID] = min(firstEpisode[fileID] ?? .max, episode.episodeNumber)
        }
        let grouped = Dictionary(grouping: files.values) { $0.seasonNumber ?? seasonOfFile[$0.id] ?? 0 }
        return grouped.keys.sorted { lhs, rhs in
            if lhs == 0 { return false }
            if rhs == 0 { return true }
            return lhs > rhs
        }.map { season in
            let sorted = (grouped[season] ?? []).sorted { lhs, rhs in
                let left = firstEpisode[lhs.id] ?? .max, right = firstEpisode[rhs.id] ?? .max
                if left != right { return left < right }
                return (lhs.relativePath ?? "") < (rhs.relativePath ?? "")
            }
            return SeasonFiles(seasonNumber: season, files: sorted)
        }
    }

    /// Deletes files from disk. On success the selection ends and the series reloads.
    /// Saves the Edit Series form. An unchanged draft sends nothing.
    public func save(_ draft: SeriesEditDraft, moveFiles: Bool) async -> Bool {
        guard !draft.isEmpty else { return true }
        do {
            try await client.updateSeries(id: seriesID, draft, moveFiles: moveFiles)
        } catch {
            lastActionError = error
            return false
        }
        await load()
        return true
    }

    /// Saves an edit to files. Like a delete: on success the selection ends; either way the screen reloads.
    public func updateFiles(ids: [Int], with edit: FileEdit) async -> Bool {
        do {
            try await client.updateEpisodeFiles(ids: ids, with: edit)
        } catch {
            lastActionError = error
            await load()
            return false
        }
        selection.end()
        await load()
        return true
    }

    public func deleteFiles(ids: [Int]) async -> Bool {
        do {
            try await client.deleteEpisodeFiles(ids: ids)
        } catch {
            // A bulk delete can fail partway, so reload to show what's really left. The selection is
            // pruned, not ended, so the user can retry the rest.
            lastActionError = error
            await load()
            return false
        }
        selection.end()
        await load()
        return true
    }

    private func locate(_ episodeID: Int) -> (Int, Int)? {
        for (season, episodes) in episodesBySeason {
            if let index = episodes.firstIndex(where: { $0.id == episodeID }) { return (season, index) }
        }
        return nil
    }
}

public struct SeasonFiles: Identifiable, Hashable, Sendable {
    public let seasonNumber: Int
    public let files: [EpisodeFile]
    public var id: Int { seasonNumber }
    public var totalSize: Int64 { files.reduce(0) { $0 + $1.size } }

    public init(seasonNumber: Int, files: [EpisodeFile]) {
        self.seasonNumber = seasonNumber
        self.files = files
    }
}

func with<T>(_ value: T, _ change: (inout T) -> Void) -> T {
    var copy = value
    change(&copy)
    return copy
}
