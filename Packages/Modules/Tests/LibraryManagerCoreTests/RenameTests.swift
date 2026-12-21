import Core
import Foundation
import Testing
@testable import LibraryManagerCore

@MainActor
@Suite struct RenameTests {
    func preview(_ id: Int) -> RenamePreview { RenamePreview(id: id, existingPath: "old\(id).mkv", newPath: "new\(id).mkv") }

    @Test func decodesSonarrAndRadarrPreviews() throws {
        let sonarr = try JSONDecoder().decode([RenamePreview].self, from: Data(#"[{"seriesId":1,"seasonNumber":1,"episodeNumbers":[1],"episodeFileId":4,"existingPath":"a.mkv","newPath":"b.mkv"}]"#.utf8))
        let radarr = try JSONDecoder().decode([RenamePreview].self, from: Data(#"[{"movieId":7,"movieFileId":9,"existingPath":"c.mkv","newPath":"d.mkv"}]"#.utf8))
        #expect(sonarr == [RenamePreview(id: 4, existingPath: "a.mkv", newPath: "b.mkv")])
        #expect(radarr == [RenamePreview(id: 9, existingPath: "c.mkv", newPath: "d.mkv")])
    }

    @Test func showsFileNamesWhenTheyChange() {
        let names = RenamePreview(id: 1, existingPath: "Season 1/Old.mkv", newPath: "Season 1/New.mkv").displayNames
        #expect(names.existing == "Old.mkv")
        #expect(names.new == "New.mkv")
    }

    @Test func showsWholePathsWhenOnlyTheFolderChanges() {
        let names = RenamePreview(id: 1, existingPath: "Season 1/Show.mkv", newPath: "Season 01/Show.mkv").displayNames
        #expect(names.existing == "Season 1/Show.mkv")
        #expect(names.new == "Season 01/Show.mkv")
    }

    @Test func loadSelectsEveryPreview() async {
        let items = [preview(5), preview(4)]
        let model = RenameModel { () async throws(APIError) -> [RenamePreview] in items }
        await model.load()
        #expect(model.previews.value?.count == 2)
        #expect(model.selectedIDs == [4, 5])
        #expect(model.buttonTitle == "Rename 2 Files")
    }

    @Test func toggleChangesCountAndTitle() async {
        let items = [preview(4), preview(5)]
        let model = RenameModel { () async throws(APIError) -> [RenamePreview] in items }
        await model.load()
        model.toggle(4)
        #expect(model.selectedIDs == [5])
        #expect(model.buttonTitle == "Rename 1 File")
        model.toggle(4)
        #expect(model.selectedIDs == [4, 5])
    }

    @Test func emptyPreviewHasNothingToRename() async {
        let model = RenameModel { () async throws(APIError) -> [RenamePreview] in [] }
        await model.load()
        #expect(model.previews.value == [])
        #expect(model.selectedIDs.isEmpty)
    }

    @Test func loadFailureIsKept() async {
        let model = RenameModel { () async throws(APIError) -> [RenamePreview] in throw .notFound }
        await model.load()
        guard case .failed(.notFound, _) = model.previews else { Issue.record("expected failure"); return }
    }
}

@Suite struct CommandFeedbackTests {
    typealias R = SearchFeedback.Result

    @Test func renameWordsForEachOutcome() {
        let words = CommandFeedback.rename("Dune")
        #expect(words.working == "Renaming files for Dune…")
        #expect(words.result(nil) == R(text: "Rename started for Dune", isFailure: false))
        #expect(words.result(.finished(message: "done")) == R(text: "Renamed files for Dune", isFailure: false))
        #expect(words.result(.failed("disk full")) == R(text: "Rename failed: disk full", isFailure: true))
        #expect(words.result(.stillRunning) == R(text: "Still renaming files for Dune on the server", isFailure: false))
    }

    @Test func refreshWordsForEachOutcome() {
        let words = CommandFeedback.refresh("Dune")
        #expect(words.working == "Refreshing Dune…")
        #expect(words.result(nil) == R(text: "Refresh started for Dune", isFailure: false))
        #expect(words.result(.finished(message: nil)) == R(text: "Refreshed Dune", isFailure: false))
        #expect(words.result(.failed("boom")) == R(text: "Refresh failed: boom", isFailure: true))
        #expect(words.result(.stillRunning) == R(text: "Still refreshing Dune on the server", isFailure: false))
    }

    @Test func automaticImportWordsForEachOutcome() {
        let words = CommandFeedback.automaticImport("Downloads")
        #expect(words.working == "Importing from Downloads…")
        #expect(words.result(nil) == R(text: "Import started for Downloads", isFailure: false))
        #expect(words.result(.finished(message: nil)) == R(text: "Imported from Downloads", isFailure: false))
        #expect(words.result(.failed("boom")) == R(text: "Import failed: boom", isFailure: true))
        #expect(words.result(.stillRunning) == R(text: "Still importing from Downloads on the server", isFailure: false))
    }

    @Test func searchWordsUnchanged() {
        let words = CommandFeedback.search("Dune")
        #expect(words.working == SearchFeedback.working(for: "Dune"))
        for outcome: CommandOutcome? in [nil, .finished(message: "1 reports downloaded."), .failed("x"), .stillRunning] {
            #expect(words.result(outcome) == SearchFeedback.result(outcome, for: "Dune"))
        }
    }
}
