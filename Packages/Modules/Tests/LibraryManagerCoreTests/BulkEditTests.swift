import Core
import Foundation
import Testing
@testable import LibraryManagerCore

@Suite struct BulkEditTests {
    @Test func promptForOne() throws {
        let prompt = try #require(MediaDeletePrompt(titles: ["Dune"], nounPlural: "movies", deleteFiles: false))
        #expect(prompt.title == "Delete Dune?")
        #expect(prompt.filesNote == "Files stay on disk.")
    }

    @Test func promptCountsManyTitles() throws {
        let prompt = try #require(MediaDeletePrompt(titles: ["A", "B", "C", "D", "E"], nounPlural: "movies", deleteFiles: true))
        #expect(prompt.title == "Delete 5 movies?")
        #expect(prompt.filesNote == "Their files will be deleted from disk.")
    }

    @Test func deletePromptSaysFilesStay() throws {
        let keep = try #require(MediaDeletePrompt(titles: ["A", "B"], nounPlural: "series", deleteFiles: false))
        #expect(keep.title == "Delete 2 series?")
        #expect(keep.filesNote == "Files stay on disk.")
        let one = try #require(MediaDeletePrompt(titles: ["A"], nounPlural: "series", deleteFiles: true))
        #expect(one.filesNote == "Its files will be deleted from disk.")
    }

    @Test func noTitlesNoPrompt() {
        #expect(MediaDeletePrompt(titles: [], nounPlural: "movies", deleteFiles: false) == nil)
    }

    @Test func tagModeTitles() {
        #expect(TagMode.allCases.map(\.title) == ["Add", "Remove", "Replace"])
    }

    @Test func editorEndpoints() {
        let put = ManagerAPI.editor("series", .object([:]))
        #expect(put.method == .put)
        #expect(put.path == "api/v3/series/editor")
        let delete = ManagerAPI.deleteEditor("movie", .object([:]))
        #expect(delete.method == .delete)
        #expect(delete.path == "api/v3/movie/editor")
    }
}
