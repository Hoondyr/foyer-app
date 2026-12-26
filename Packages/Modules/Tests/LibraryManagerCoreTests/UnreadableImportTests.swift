import Core
import Foundation
import Testing
import TestSupport
@testable import LibraryManagerCore

/// Files whose names the server can't read, such as a movie split into S01E01 to S01E03. Radarr
/// and Sonarr answer the whole re-check with a 500 for them, but import them when asked.
@Suite struct UnreadableImportTests {
    /// Fails like Radarr when any file's name can't be read; otherwise every file comes back clean.
    struct FakeImporter: ManualImporting {
        let kind = ImportKind.movie
        var failure = APIError.server(status: 500, message: "Unable to parse movie info from path: /downloads/Short.S01E01.mkv")

        func reprocess(_ files: [ManualImportFile]) async throws(APIError) -> [ManualImportFile] {
            if files.contains(where: { $0.path.contains("S01E") }) { throw failure }
            return files.map { file in
                var clean = file
                clean.rejections = []
                return clean
            }
        }

        func files(_ source: ImportSource) async throws(APIError) -> [ManualImportFile] { [] }
        func folders(in path: String) async throws(APIError) -> FolderListing { throw .notFound }
        func importAutomatically(folder: String) async throws(APIError) -> Int? { nil }
        func startImport(_ files: [ManualImportFile], mode: ImportMode) async throws(APIError) -> Int? { nil }
        func commandStatus(id: Int) async throws(APIError) -> CommandStatus { throw .notFound }
        func mediaChoices() async throws(APIError) -> [ImportMediaChoice] { [] }
        func episodes(seriesID: Int) async throws(APIError) -> [ImportEpisode] { [] }
        func qualities() async throws(APIError) -> [QualityOption] { [] }
        func languages() async throws(APIError) -> [LanguageOption] { [] }
    }

    func file(_ name: String) throws -> ManualImportFile {
        let json = """
        {"path": "/downloads/\(name)", "relativePath": "\(name)", "size": 1,
         "quality": {"quality": {"id": 3, "name": "WEBDL-1080p"}}, "languages": [{"id": 8, "name": "Japanese"}],
         "rejections": [{"reason": "Unknown Movie", "type": "permanent"}]}
        """
        return try JSONDecoder.server.decode(ManualImportFile.self, from: Data(json.utf8))
    }

    let parts = ["Short.S01E01.mkv", "Short.S01E02.mkv", "Short.S01E03.mkv"]

    @Test func onePartCanBeImported() async throws {
        var model = ManualImportModel(kind: .movie, files: try parts.map(file))
        let changed = model.apply(.media(id: 38, title: "Short", year: 2026), to: ["/downloads/Short.S01E01.mkv"])
        model.merge(try await FakeImporter().recheck(changed))
        #expect(model.selection == ["/downloads/Short.S01E01.mkv"])
        #expect(model.canImport)
        #expect(model.files[0].matchLine(.movie) == "Short (2026)")
        // Import still asks first, and "Unknown Movie" is gone now that a movie is picked.
        #expect(model.selectedWithProblems.map(\.rejections) == [["Unable to parse file"]])
    }

    @Test func unreadableFileWithoutAMovieStaysUnselected() async throws {
        var model = ManualImportModel(kind: .movie, files: [try file(parts[0])])
        model.merge(RecheckResult(files: [], unreadablePaths: [model.files[0].path]))
        #expect(model.selection.isEmpty)
    }

    /// One unreadable name doesn't cost the other files their check.
    @Test func readableFilesInTheBatchAreStillChecked() async throws {
        let names = ["Dune.2021.mkv", parts[0], "Arrival.2016.mkv", parts[1], "Heat.1995.mkv"]
        let result = try await FakeImporter().recheck(names.map(file))
        #expect(result.files.map(\.relativePath) == ["Dune.2021.mkv", "Arrival.2016.mkv", "Heat.1995.mkv"])
        #expect(result.unreadablePaths == ["/downloads/Short.S01E01.mkv", "/downloads/Short.S01E02.mkv"])
    }

    @Test(arguments: [
        APIError.server(status: 500, message: "database is locked"), .server(status: 500, message: nil),
        .server(status: 503, message: "Unable to parse movie info from path: x"), .timedOut, .unauthorized,
    ])
    func otherErrorsAreThrown(_ failure: APIError) async throws {
        let files = try parts.map(file)
        await #expect(throws: failure) { try await FakeImporter(failure: failure).recheck(files) }
    }

    @Test func knowsBothServersErrors() {
        #expect(APIError.server(status: 500, message: "Unable to parse movie info from path: /a.mkv").isUnreadableFileName)
        #expect(APIError.server(status: 500, message: "Unable to parse episode info from path: /a.mkv").isUnreadableFileName)
    }

    @Test func recheckTexts() {
        #expect(ImportFeedback.rechecked(problems: 0, unreadable: 0) == "Ready to import")
        #expect(ImportFeedback.rechecked(problems: 1, unreadable: 1) == "File name not recognised, but you can import it")
        #expect(ImportFeedback.rechecked(problems: 3, unreadable: 3) == "3 file names not recognised, but you can import them")
        #expect(ImportFeedback.rechecked(problems: 1, unreadable: 0) == "1 file still has problems")
        #expect(ImportFeedback.rechecked(problems: 3, unreadable: 1) == "3 files still have problems")
    }
}
