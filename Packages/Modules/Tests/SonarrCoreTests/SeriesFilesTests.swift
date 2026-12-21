import Core
import Foundation
import LibraryManagerCore
import Testing
@testable import SonarrCore

@MainActor
@Suite struct SeriesFilesTests {
    let fake = FakeSonarr()

    func episode(_ id: Int, season: Int, number: Int, fileID: Int? = nil) -> Episode {
        Episode(id: id, seriesId: 1, seasonNumber: season, episodeNumber: number, hasFile: fileID != nil, episodeFileId: fileID)
    }

    func file(_ id: Int, season: Int?, size: Int64 = 100, path: String = "f.mkv") -> EpisodeFile {
        EpisodeFile(id: id, size: size, qualityName: "q", relativePath: path, seasonNumber: season)
    }

    func loadedModel(files: [EpisodeFile], episodes: [Episode]) async -> SeriesDetailModel {
        let seasons = (0...2).map { Season(seasonNumber: $0, monitored: true) }
        await fake.set(series: [Series(id: 1, title: "Show", seasons: seasons)])
        await fake.set(episodes: episodes)
        await fake.set(files: files)
        let model = SeriesDetailModel(seriesID: 1, client: fake)
        await model.load()
        return model
    }

    @Test func fileSeasonsNewestFirstSpecialsLast() async {
        let model = await loadedModel(
            files: [file(1, season: 0, size: 10), file(2, season: 1, size: 20), file(3, season: 1, size: 30), file(4, season: 2, size: 40)],
            episodes: [episode(10, season: 1, number: 2, fileID: 2), episode(11, season: 1, number: 1, fileID: 3)]
        )
        #expect(model.fileSeasons.map(\.seasonNumber) == [2, 1, 0])
        #expect(model.fileSeasons[1].files.map(\.id) == [3, 2])
        #expect(model.fileSeasons[1].totalSize == 50)
        #expect(model.fileCount == 4)
        #expect(model.filesSize == 100)
    }

    @Test func fileWithoutSeasonUsesItsEpisode() async {
        let model = await loadedModel(files: [file(7, season: nil)], episodes: [episode(10, season: 2, number: 3, fileID: 7)])
        #expect(model.fileSeasons.map(\.seasonNumber) == [2])
    }

    @Test func episodeNumbersForMultiEpisodeFile() async {
        let model = await loadedModel(
            files: [file(7, season: 1)],
            episodes: [episode(11, season: 1, number: 6, fileID: 7), episode(10, season: 1, number: 5, fileID: 7), episode(12, season: 1, number: 7)]
        )
        #expect(model.episodeNumbers(forFile: 7) == [5, 6])
    }

    @Test func orphanFileStillListed() async {
        let model = await loadedModel(files: [file(8, season: 1)], episodes: [episode(10, season: 1, number: 1)])
        #expect(model.fileSeasons.first { $0.seasonNumber == 1 }?.files.map(\.id) == [8])
        #expect(model.episodeNumbers(forFile: 8) == [])
    }

    @Test func deleteReloadsAndEndsSelection() async {
        let model = await loadedModel(files: [file(5, season: 1), file(6, season: 1)], episodes: [])
        model.selection = FileSelection(isSelecting: true, ids: [5])
        let deleted = await model.deleteFiles(ids: [5])
        #expect(deleted)
        let calls = await fake.calls
        let index = calls.firstIndex(of: "delete-files/[5]")
        #expect(index != nil)
        #expect(calls[(index ?? 0)...].contains("series/1"))
        #expect(model.files[5] == nil)
        #expect(model.files[6] != nil)
        #expect(!model.selection.isSelecting)
    }

    @Test func failedDeleteKeepsFilesAndReportsError() async {
        let model = await loadedModel(files: [file(5, season: 1)], episodes: [])
        model.selection = FileSelection(isSelecting: true, ids: [5])
        await fake.set(failure: .notFound)
        let deleted = await model.deleteFiles(ids: [5])
        #expect(!deleted)
        #expect(model.lastActionError == .notFound)
        #expect(model.files[5] != nil)
        #expect(model.selection.ids == [5])
        #expect(model.selection.isSelecting)
    }

    @Test func updateFilesReloadsAndEndsSelection() async {
        let model = await loadedModel(files: [file(1, season: 1), file(2, season: 1)], episodes: [])
        model.selection = FileSelection(isSelecting: true, ids: [1, 2])
        let saved = await model.updateFiles(ids: [1, 2], with: FileEdit(releaseGroup: "NEW"))
        #expect(saved)
        let calls = await fake.calls
        let index = calls.firstIndex(of: "update-files/[1, 2]")
        #expect(index != nil)
        #expect(calls[(index ?? 0)...].contains("files"))
        #expect(!model.selection.isSelecting)
    }

    @Test func updateFailureKeepsSelectionAndReloads() async {
        let model = await loadedModel(files: [file(1, season: 1)], episodes: [])
        model.selection = FileSelection(isSelecting: true, ids: [1])
        await fake.set(deleteFailure: .notFound)
        let saved = await model.updateFiles(ids: [1], with: FileEdit(releaseGroup: "NEW"))
        #expect(!saved)
        #expect(model.lastActionError == .notFound)
        #expect(model.selection.isSelecting)
        let calls = await fake.calls
        let index = calls.firstIndex(of: "update-files/[1]")
        #expect(calls[(index ?? 0)...].contains("files"))
    }

    @Test func reloadPrunesSelection() async {
        let model = await loadedModel(files: [file(5, season: 1), file(6, season: 1)], episodes: [])
        model.selection = FileSelection(isSelecting: true, ids: [5, 6])
        await fake.set(files: [file(6, season: 1)])
        await model.load()
        #expect(model.selection.ids == [6])
    }

    @Test func failedDeleteStillReloadsAndKeepsSelection() async {
        let model = await loadedModel(files: [file(5, season: 1), file(6, season: 1)], episodes: [])
        model.selection = FileSelection(isSelecting: true, ids: [5, 6])
        await fake.set(deleteFailure: .server(status: 500, message: "Permission denied"))
        // The server removed file 5 before failing on 6.
        await fake.set(files: [file(6, season: 1)])
        let deleted = await model.deleteFiles(ids: [5, 6])
        #expect(!deleted)
        #expect(model.lastActionError == .server(status: 500, message: "Permission denied"))
        #expect(model.files[5] == nil)
        #expect(model.selection.ids == [6])
        #expect(model.selection.isSelecting)
    }

    @Test func selectModeEndsWhenNoFilesLeft() async {
        let model = await loadedModel(files: [file(5, season: 1)], episodes: [episode(1, season: 1, number: 1, fileID: 5)])
        model.selection = FileSelection(isSelecting: true, ids: [5])
        await fake.set(files: [])
        await model.load()
        #expect(!model.selection.isSelecting)
        #expect(model.selection.ids.isEmpty)
    }
}
