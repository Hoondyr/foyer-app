import Core
import Foundation
import Testing
import TestSupport
@testable import LibraryManagerCore

func importFiles(_ name: String) throws -> [ManualImportFile] {
    try JSONDecoder.server.decode([ManualImportFile].self, from: fixture(name, in: .module))
}

func episode(_ id: Int, _ number: Int, season: Int = 1) -> ImportEpisode {
    ImportEpisode(id: id, seasonNumber: season, episodeNumber: number, title: nil, hasFile: false)
}

func keys(_ value: JSONValue) -> Set<String> {
    guard case let .object(object) = value else { return [] }
    return Set(object.keys)
}

@Suite struct ManualImportFileTests {
    @Test func decodesSonarrFiles() throws {
        let files = try importFiles("manualimport-sonarr")
        #expect(files.count == 2)
        let main = files[0]
        #expect(main.id == main.path)
        #expect(main.relativePath == "The.Expanse.S01E05E06.1080p.mkv")
        #expect(main.folderName == "The.Expanse.S01E05E06.1080p")
        #expect(main.size == 2_147_483_648)
        #expect(main.downloadID == "QB123")
        #expect(main.mediaID == 1)
        #expect(main.mediaTitle == "The Expanse")
        #expect(main.seasonNumber == 1)
        #expect(main.episodes.map(\.episodeNumber) == [5, 6])
        #expect(main.episodes[1].hasFile)
        #expect(main.qualityName == "WEBDL-1080p")
        #expect(main.languageNames == ["English"])
        #expect(main.releaseGroup == "NTb")
        #expect(main.releaseType == .string("multiEpisode"))
        #expect(main.rejections.isEmpty)
        let sample = files[1]
        #expect(sample.rejections == ["Sample"])
        #expect(sample.episodes.isEmpty)
        #expect(sample.releaseGroup == nil)
    }

    @Test func decodesRadarrFile() throws {
        let file = try #require(try importFiles("manualimport-radarr").first)
        #expect(file.mediaID == 7)
        #expect(file.mediaTitle == "Dune")
        #expect(file.mediaYear == 2021)
        #expect(file.languageNames == ["English", "French"])
        #expect(file.rejections == ["Not an upgrade"])
        #expect(file.seasonNumber == nil)
    }

    @Test func decodesReprocessReplyWithoutSeries() throws {
        let file = try #require(try importFiles("manualimport-reprocess-sonarr").first)
        #expect(file.mediaID == 1)
        #expect(file.mediaTitle == nil)
        #expect(file.size == 0)
        #expect(file.episodes.map(\.id) == [107])
    }

    @Test func toleratesMissingFields() throws {
        let body = #"[{"path": "/d/a.mkv"}]"#
        let file = try #require(try JSONDecoder.server.decode([ManualImportFile].self, from: Data(body.utf8)).first)
        #expect(file.relativePath == "a.mkv")
        #expect(file.quality == nil)
        #expect(file.qualityName == "Unknown")
        #expect(file.languages == .array([]))
        #expect(file.rejections.isEmpty)
        #expect(file.indexerFlags == 0)
    }

    @Test func matchLines() throws {
        var file = try importFiles("manualimport-sonarr")[0]
        #expect(file.matchLine(.series) == "The Expanse · S1 · E5–E6")
        file.episodes = [episode(101, 1), episode(103, 3)]
        #expect(file.matchLine(.series) == "The Expanse · S1 · E1, E3")
        file.episodes = [episode(101, 1), episode(102, 2), episode(103, 3), episode(105, 5)]
        #expect(file.matchLine(.series) == "The Expanse · S1 · E1–E3, E5")
        file.episodes = []
        #expect(file.matchLine(.series) == "The Expanse · S1 · No episodes")
        file.seasonNumber = nil
        #expect(file.matchLine(.series) == "The Expanse · No season")
        file.mediaID = nil
        file.mediaTitle = nil
        #expect(file.matchLine(.series) == "No series chosen")

        var movie = try importFiles("manualimport-radarr")[0]
        #expect(movie.matchLine(.movie) == "Dune (2021)")
        movie.mediaYear = nil
        #expect(movie.matchLine(.movie) == "Dune")
        movie.mediaID = nil
        movie.mediaTitle = nil
        #expect(movie.matchLine(.movie) == "No movie chosen")
    }

    @Test func sonarrReprocessItem() throws {
        let file = try importFiles("manualimport-sonarr")[0]
        let item = file.reprocessItem(.series)
        #expect(keys(item) == ["path", "seriesId", "seasonNumber", "episodeIds", "quality", "languages", "releaseGroup", "downloadId", "indexerFlags", "releaseType"])
        #expect(item["episodeIds"] == .array([.number(105), .number(106)]))
        #expect(item["seriesId"] == .number(1))
        #expect(item["quality"] == file.quality)
        #expect(item["languages"] == file.languages)
        #expect(item["releaseType"] == .string("multiEpisode"))
    }

    @Test func sonarrImportItem() throws {
        let item = try importFiles("manualimport-sonarr")[0].importItem(.series)
        #expect(keys(item) == ["path", "folderName", "seriesId", "episodeIds", "quality", "languages", "releaseGroup", "indexerFlags", "releaseType", "downloadId"])
    }

    @Test func radarrItems() throws {
        let file = try importFiles("manualimport-radarr")[0]
        #expect(keys(file.importItem(.movie)) == ["path", "folderName", "movieId", "quality", "languages", "releaseGroup", "indexerFlags", "downloadId"])
        #expect(keys(file.reprocessItem(.movie)) == ["path", "movieId", "quality", "languages", "releaseGroup", "downloadId", "indexerFlags"])
        #expect(file.importItem(.movie)["movieId"] == .number(7))
    }

    @Test func nilQualityIsOmitted() throws {
        var file = try importFiles("manualimport-sonarr")[0]
        file.quality = nil
        #expect(file.importItem(.series)["quality"] == nil)
        #expect(file.reprocessItem(.series)["quality"] == nil)
    }

    @Test func qualityOptionModelJSON() throws {
        let qualities = try JSONDecoder.server.decode([QualityOption].self, from: fixture("qualitydefinition", in: .module))
        #expect(qualities.map(\.name) == ["Unknown", "WEBDL-1080p", "Bluray-1080p"])
        #expect(qualities.map(\.id) == [0, 3, 7])
        let bluray = qualities[2]
        #expect(bluray.modelJSON["quality"] == bluray.raw)
        #expect(bluray.modelJSON["quality"]?["source"] == .string("bluray"))
        #expect(bluray.modelJSON["revision"] == .object(["version": .number(1), "real": .number(0), "isRepack": .bool(false)]))
    }

    @Test func decodesLanguages() throws {
        let languages = try JSONDecoder.server.decode([LanguageOption].self, from: fixture("language", in: .module))
        #expect(languages.map(\.name) == ["Unknown", "English", "French"])
    }

    @Test func importModes() {
        // Same two choices as Radarr's and Sonarr's own Manual Import, and no "Auto".
        #expect(ImportMode.allCases.map(\.rawValue) == ["move", "copy"])
        #expect(ImportMode.allCases.map(\.title) == ["Move Files", "Hardlink/Copy Files"])
        #expect(ImportKind.series.mediaKey == "seriesId")
        #expect(ImportKind.movie.mediaKey == "movieId")
    }
}
