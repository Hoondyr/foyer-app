import Core
import Foundation
import Testing
import TestSupport
@testable import LibraryManagerCore

@Suite struct ManualImportModelTests {
    /// The fixture with its clean file ticked, as after the user ticks it.
    func model() throws -> ManualImportModel {
        var model = ManualImportModel(kind: .series, files: try importFiles("manualimport-sonarr"))
        model.toggle(mainPath)
        return model
    }

    var mainPath: String { "/downloads/The.Expanse.S01E05E06.1080p/The.Expanse.S01E05E06.1080p.mkv" }
    var samplePath: String { "/downloads/The.Expanse.S01E05E06.1080p/sample.mkv" }

    /// Nothing starts ticked, as in Sonarr's own Manual Import.
    @Test func nothingStartsSelected() throws {
        let model = ManualImportModel(kind: .series, files: try importFiles("manualimport-sonarr"))
        #expect(model.selection.isEmpty)
        // Hardlink/Copy is chosen at first; Move is the other choice.
        #expect(model.mode == .copy)
    }

    /// The subtitle counts the whole list and names the mode.
    @Test func statusLineCountsAndMode() throws {
        var model = try model()
        #expect(model.statusLine == "1 of 2 selected · Hardlink/Copy")
        model.mode = .move
        #expect(model.statusLine == "1 of 2 selected · Move")
        model.selectNone()
        #expect(model.statusLine == "0 of 2 selected · Move")
    }

    @Test func importTitleCounts() throws {
        var model = try model()
        #expect(model.importTitle == "Import 1 File")
        #expect(model.canImport)
        model.selectAll()
        #expect(model.importTitle == "Import 2 Files")
        model.selectNone()
        #expect(model.importTitle == "Import Files")
        #expect(!model.canImport)
    }

    @Test func emptyModelCannotImport() {
        let model = ManualImportModel(kind: .series, files: [])
        #expect(!model.canImport)
        #expect(model.selectedFiles.isEmpty)
    }

    @Test func toggleAndSelectedFilesKeepListOrder() throws {
        var model = try model()
        model.toggle(samplePath)
        #expect(model.selectedFiles.map(\.path) == [mainPath, samplePath])
        model.toggle(mainPath)
        #expect(model.selectedFiles.map(\.path) == [samplePath])
    }

    @Test func selectedWithProblemsListsOnlySelected() throws {
        var model = try model()
        #expect(model.selectedWithProblems.isEmpty)
        model.selectAll()
        #expect(model.selectedWithProblems.map(\.path) == [samplePath])
    }

    @Test func changingSeriesClearsSeasonAndEpisodes() throws {
        var model = try model()
        let changed = model.apply(.media(id: 9, title: "Foundation", year: 2021), to: [mainPath, samplePath])
        #expect(changed.map(\.path) == [mainPath, samplePath])
        for file in model.files {
            #expect(file.mediaID == 9)
            #expect(file.mediaTitle == "Foundation")
            #expect(file.mediaYear == 2021)
            #expect(file.seasonNumber == nil)
            #expect(file.episodes.isEmpty)
        }
        // The selection is untouched until the re-check comes back.
        #expect(model.selection == [mainPath])
    }

    @Test func movieChangeKeepsNoSeason() throws {
        var model = ManualImportModel(kind: .movie, files: try importFiles("manualimport-radarr"))
        let path = model.files[0].path
        model.apply(.media(id: 8, title: "Arrival", year: 2016), to: [path])
        #expect(model.files[0].matchLine(.movie) == "Arrival (2016)")
    }

    @Test func changingSeasonClearsEpisodes() throws {
        var model = try model()
        model.apply(.season(2), to: [mainPath])
        #expect(model.files[0].seasonNumber == 2)
        #expect(model.files[0].episodes.isEmpty)
        #expect(model.files[1].seasonNumber == 1)
    }

    @Test func settingEpisodes() throws {
        var model = try model()
        model.apply(.episodes([episode(107, 7)]), to: [samplePath])
        #expect(model.files[1].episodes.map(\.id) == [107])
    }

    @Test func newQualityUsesModelJSON() throws {
        var model = try model()
        let option = QualityOption(id: 7, name: "Bluray-1080p", raw: .object(["id": .number(7), "name": .string("Bluray-1080p")]))
        model.apply(.quality(option), to: [mainPath])
        #expect(model.files[0].quality == option.modelJSON)
        #expect(model.files[0].qualityName == "Bluray-1080p")
    }

    @Test func languagesBecomeIdNameArray() throws {
        var model = try model()
        model.apply(.languages([LanguageOption(id: 2, name: "French"), LanguageOption(id: 1, name: "English")]), to: [mainPath])
        #expect(model.files[0].languages == .array([
            .object(["id": .number(2), "name": .string("French")]),
            .object(["id": .number(1), "name": .string("English")]),
        ]))
    }

    @Test func emptyReleaseGroupBecomesNil() throws {
        var model = try model()
        model.apply(.releaseGroup("  "), to: [mainPath])
        #expect(model.files[0].releaseGroup == nil)
        model.apply(.releaseGroup("FLUX"), to: [mainPath])
        #expect(model.files[0].releaseGroup == "FLUX")
    }

    @Test func applyIgnoresUnknownIDs() throws {
        var model = try model()
        let changed = model.apply(.season(3), to: ["/nope"])
        #expect(changed.isEmpty)
        #expect(model.files.map(\.seasonNumber) == [1, 1])
    }

    @Test func cleanRecheckSelectsFile() throws {
        var model = try model()
        let reply = try importFiles("manualimport-reprocess-sonarr")
        model.merge(rechecked: reply)
        #expect(model.selection == [mainPath, samplePath])
        #expect(model.files[1].rejections.isEmpty)
    }

    @Test func problemRecheckKeepsSelection() throws {
        var model = try model()
        var stillBroken = model.files
        stillBroken[0].rejections = ["Not an upgrade"]
        stillBroken[1].rejections = ["Sample"]
        model.merge(rechecked: stillBroken)
        #expect(model.selection == [mainPath])
        #expect(model.files[0].rejections == ["Not an upgrade"])
    }

    @Test func mergeKeepsPersonChoices() throws {
        var model = try model()
        model.apply(.episodes([episode(105, 5)]), to: [samplePath])
        model.apply(.releaseGroup("Mine"), to: [samplePath])
        let reply = try importFiles("manualimport-reprocess-sonarr")
        model.merge(rechecked: reply)
        let sample = model.files[1]
        #expect(sample.mediaTitle == "The Expanse")
        #expect(sample.episodes.map(\.id) == [105])
        #expect(sample.releaseGroup == "Mine")
        #expect(sample.size == 10_485_760)
        #expect(sample.relativePath == "sample.mkv")
    }

    @Test func mergeFillsWhatThePersonLeftEmpty() throws {
        var model = try model()
        let reply = try importFiles("manualimport-reprocess-sonarr")
        model.merge(rechecked: reply)
        #expect(model.files[1].episodes.map(\.id) == [107])
    }

    @Test func mergeIgnoresUnknownPaths() throws {
        var model = try model()
        let before = model.files
        let other = try importFiles("manualimport-radarr")
        model.merge(rechecked: other)
        #expect(model.files == before)
        #expect(model.selection == [mainPath])
    }

    @Test func failedRecheckChangesNothingElse() throws {
        var model = try model()
        model.apply(.season(2), to: [samplePath])
        #expect(model.files[1].seasonNumber == 2)
        #expect(model.files[1].rejections == ["Sample"])
        #expect(model.selection == [mainPath])
    }

    @Test func importFeedbackTexts() {
        #expect(ImportFeedback.working(count: 1) == "Importing 1 file…")
        #expect(ImportFeedback.working(count: 2) == "Importing 2 files…")
        #expect(ImportFeedback.result(.finished(message: nil), count: 1) == .init(text: "Imported 1 file", isFailure: false))
        #expect(ImportFeedback.result(.finished(message: "Completed"), count: 3) == .init(text: "Imported 3 files", isFailure: false))
        #expect(ImportFeedback.result(.failed("Disk full"), count: 3) == .init(text: "Import failed: Disk full", isFailure: true))
        #expect(ImportFeedback.result(.stillRunning, count: 3) == .init(text: "Still importing on the server", isFailure: false))
        #expect(ImportFeedback.result(nil, count: 3) == .init(text: "Import started", isFailure: false))
    }

    @Test func fileWithoutEpisodesBlocksImport() throws {
        var model = try model()
        model.selectAll()
        #expect(model.blockedFiles.map(\.path) == [samplePath])
        #expect(!model.canImport)
        #expect(model.blockReason == "Pick episodes for 1 file")
        model.toggle(samplePath)
        #expect(model.blockedFiles.isEmpty)
        #expect(model.blockReason == nil)
        #expect(model.canImport)
    }

    @Test func fileWithoutSeriesBlocksImport() throws {
        var model = try model()
        var files = model.files
        files[0].mediaID = nil
        model = ManualImportModel(kind: .series, files: files)
        model.selectAll()
        #expect(model.blockedFiles.count == 2)
        #expect(model.blockReason == "Pick episodes for 2 files")
    }

    @Test func movieWithoutMatchBlocksImport() throws {
        var files = try importFiles("manualimport-radarr")
        files[0].mediaID = nil
        files[0].rejections = []
        var model = ManualImportModel(kind: .movie, files: files)
        model.selectAll()
        #expect(!model.canImport)
        #expect(model.blockReason == "Pick a movie for 1 file")
    }

    // MARK: Big folders, search and order

    /// A file as Sonarr sends it from a folder of over 100 files: not parsed at all.
    func unparsed(_ name: String) throws -> ManualImportFile {
        let json = """
        {"path": "/downloads/\(name)", "relativePath": "\(name)", "size": 1,
         "quality": {"quality": {"id": 0, "name": "Unknown"}, "revision": {"version": 1, "real": 0, "isRepack": false}},
         "languages": [{"id": 0, "name": "Unknown"}], "rejections": []}
        """
        return try JSONDecoder.server.decode(ManualImportFile.self, from: Data(json.utf8))
    }

    @Test func shownFilesAreInNameOrder() throws {
        let names = ["[whomst] Blue Box - S01E20.mkv", "Apothecary S02E22.mkv", "apothecary S02E01.mkv", "Blue Box - S01E3.mkv", "Blue Box - S01E10.mkv"]
        let model = ManualImportModel(kind: .series, files: try names.map(unparsed))
        #expect(model.shownFiles(matching: "").map(\.relativePath) == [
            "[whomst] Blue Box - S01E20.mkv", "apothecary S02E01.mkv", "Apothecary S02E22.mkv", "Blue Box - S01E3.mkv", "Blue Box - S01E10.mkv",
        ])
    }

    @Test func searchMatchesNameAndSeries() throws {
        var model = try model()
        model.apply(.media(id: 9, title: "Foundation", year: 2021), to: [samplePath])
        #expect(model.shownFiles(matching: "expanse").map(\.path) == [mainPath])
        #expect(model.shownFiles(matching: "found").map(\.path) == [samplePath])
        #expect(model.shownFiles(matching: "  ").count == 2)
    }

    @Test func selectAllCanTakeJustTheShownFiles() throws {
        var model = try model()
        model.selectNone()
        model.select(model.shownFiles(matching: "sample"))
        #expect(model.selection == [samplePath])
    }

    @Test func recheckReplacesUnknownQualityAndLanguage() throws {
        let file = try unparsed("The.Expanse.S01E05E06.1080p.mkv")
        var model = ManualImportModel(kind: .series, files: [file])
        model.apply(.media(id: 1, title: "The Expanse", year: 2015), to: [file.path])
        // Sonarr's re-check once a series is picked: the filename parsed for that series.
        let json: JSONValue = .object([
            "path": .string(file.path), "size": .number(1),
            "series": .object(["id": .number(1), "title": .string("The Expanse")]),
            "seasonNumber": .number(1),
            "episodes": .array([105, 106].map { .object(["id": .number(Double($0)), "seasonNumber": .number(1), "episodeNumber": .number(Double($0 - 100))]) }),
            "quality": .object(["quality": .object(["id": .number(3), "name": .string("WEBDL-1080p")])]),
            "languages": .array([.object(["id": .number(1), "name": .string("English")])]),
            "rejections": .array([]),
        ])
        let reply = try JSONDecoder.server.decode(ManualImportFile.self, from: JSONEncoder().encode(json))
        model.merge(rechecked: [reply])
        let merged = model.files[0]
        #expect(merged.qualityName == "WEBDL-1080p")
        #expect(merged.languageNames == ["English"])
        #expect(merged.seasonNumber == 1)
        #expect(merged.episodes.map(\.id) == [105, 106])
        #expect(model.selection == [file.path])
    }

    @Test func recheckKeepsAPickedQualityAndLanguage() throws {
        var model = try model()
        let option = QualityOption(id: 7, name: "Bluray-1080p", raw: .object(["id": .number(7), "name": .string("Bluray-1080p")]))
        model.apply(.quality(option), to: [mainPath])
        model.apply(.languages([LanguageOption(id: 2, name: "French")]), to: [mainPath])
        model.merge(rechecked: [try importFiles("manualimport-sonarr")[0]])
        #expect(model.files[0].qualityName == "Bluray-1080p")
        #expect(model.files[0].languageNames == ["French"])
    }
}
