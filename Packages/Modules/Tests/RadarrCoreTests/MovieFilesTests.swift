import Core
import Foundation
import LibraryManagerCore
import Testing
@testable import RadarrCore

@MainActor
@Suite struct MovieFilesTests {
    let fake = FakeRadarr()

    func file(_ id: Int) -> MovieFile { MovieFile(id: id, size: 10, qualityName: "q", relativePath: "m\(id).mkv") }

    func loadedModel() async -> MovieDetailModel {
        await fake.set(movies: [Movie(id: 7, title: "Dune")])
        await fake.set(files: [file(70), file(71)])
        await fake.set(extras: [ExtraFile(id: 3, relativePath: "a.srt", type: "subtitle")])
        let model = MovieDetailModel(movieID: 7, client: fake)
        await model.load()
        return model
    }

    @Test func loadFetchesFilesAndExtras() async {
        let model = await loadedModel()
        #expect(model.movie.value?.title == "Dune")
        #expect(model.files.map(\.id) == [70, 71])
        #expect(model.extras.map(\.id) == [3])
    }

    @Test func extrasFailureStillLoads() async {
        await fake.set(extrasFailure: .notFound)
        let model = await loadedModel()
        #expect(model.movie.value != nil)
        #expect(model.files.count == 2)
        #expect(model.extras.isEmpty)
    }

    @Test func deleteReloadsMovie() async {
        let model = await loadedModel()
        model.selection = FileSelection(isSelecting: true, ids: [70])
        let deleted = await model.deleteFiles(ids: [70])
        #expect(deleted)
        let calls = await fake.calls
        let index = calls.firstIndex(of: "delete-files/[70]")
        #expect(index != nil)
        #expect(calls[(index ?? 0)...].contains("movie/7"))
        #expect(model.files.map(\.id) == [71])
        #expect(!model.selection.isSelecting)
    }

    @Test func failedMovieFileDeleteKeepsFiles() async {
        let model = await loadedModel()
        model.selection = FileSelection(isSelecting: true, ids: [70])
        await fake.set(failure: .notFound)
        let deleted = await model.deleteFiles(ids: [70])
        #expect(!deleted)
        #expect(model.lastActionError == .notFound)
        #expect(model.files.count == 2)
        #expect(model.selection.ids == [70])
    }

    @Test func updateFilesReloadsAndEndsSelection() async {
        let model = await loadedModel()
        model.selection = FileSelection(isSelecting: true, ids: [70, 71])
        let saved = await model.updateFiles(ids: [70, 71], with: FileEdit(releaseGroup: "NEW"))
        #expect(saved)
        let calls = await fake.calls
        let index = calls.firstIndex(of: "update-files/[70, 71]")
        #expect(index != nil)
        #expect(calls[(index ?? 0)...].contains("files/7"))
        #expect(!model.selection.isSelecting)
    }

    @Test func updateFailureKeepsSelectionAndReloads() async {
        let model = await loadedModel()
        model.selection = FileSelection(isSelecting: true, ids: [70])
        await fake.set(updateFailure: .notFound)
        let saved = await model.updateFiles(ids: [70], with: FileEdit(releaseGroup: "NEW"))
        #expect(!saved)
        #expect(model.lastActionError == .notFound)
        #expect(model.selection.isSelecting)
        let calls = await fake.calls
        let index = calls.firstIndex(of: "update-files/[70]")
        #expect(calls[(index ?? 0)...].contains("files/7"))
    }

    @Test func selectModeEndsWhenOneFileLeft() async {
        let model = await loadedModel()
        model.selection = FileSelection(isSelecting: true, ids: [70])
        await fake.set(files: [file(71)])
        await model.load()
        // The screen only offers Select for two or more files.
        #expect(!model.selection.isSelecting)
        #expect(model.selection.ids.isEmpty)
    }
}
