import Foundation
import Testing
@testable import LibraryManagerCore

@Suite struct FileSelectionTests {
    func file(_ id: Int, _ relative: String?, path: String? = nil) -> MediaFile {
        MediaFile(id: id, size: 1, qualityName: "q", relativePath: relative, path: path)
    }

    @Test func toggleAddsAndRemoves() {
        var selection = FileSelection()
        selection.toggle(3)
        #expect(selection.ids == [3])
        selection.toggle(3)
        #expect(selection.ids.isEmpty)
    }

    @Test func selectAllThenEnd() {
        var selection = FileSelection(isSelecting: true)
        selection.selectAll([1, 2])
        #expect(selection.ids == [1, 2])
        selection.end()
        #expect(selection.ids.isEmpty)
        #expect(!selection.isSelecting)
    }

    @Test func pruneDropsVanishedIDs() {
        var selection = FileSelection(isSelecting: true, ids: [1, 2, 3])
        selection.prune(to: [2, 3, 4])
        #expect(selection.ids == [2, 3])
        #expect(selection.isSelecting)
    }

    @Test func promptForOneFile() throws {
        let prompt = try #require(FileDeletePrompt(files: [file(5, "Season 01/a.mkv")]))
        #expect(prompt.title == "Delete this file from disk?")
        #expect(prompt.message == "a.mkv")
        #expect(prompt.ids == [5])
    }

    @Test func promptForSeveralFiles() throws {
        let prompt = try #require(FileDeletePrompt(files: [file(1, "S1/a.mkv"), file(2, nil, path: "/tv/b.mkv"), file(3, nil)]))
        #expect(prompt.title == "Delete 3 files from disk?")
        #expect(prompt.message == "3 files · 3 bytes\na.mkv\nb.mkv\nFile 3")
        #expect(prompt.ids == [1, 2, 3])
    }

    @Test func promptCapsPathList() throws {
        let files = (1...18).map { file($0, "Season 02/Arcane (2021) - S02E\($0) - Long Title [Bluray-2160p].mkv") }
        let prompt = try #require(FileDeletePrompt(files: files))
        let lines = prompt.message.split(separator: "\n")
        #expect(lines.count == 5)
        #expect(lines[0].hasPrefix("18 files · "))
        #expect(lines[1] == "Arcane (2021) - S02E1 - Long Title [Bluray-2160p].mkv")
        #expect(lines.last == "and 15 more")
        #expect(prompt.ids.count == 18)
    }

    @Test func promptForNoFilesIsNil() {
        #expect(FileDeletePrompt(files: []) == nil)
    }
}
