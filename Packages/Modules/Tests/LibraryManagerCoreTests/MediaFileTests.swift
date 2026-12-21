import Core
import Foundation
import Testing
import TestSupport
@testable import LibraryManagerCore

func mediaFile(_ name: String) throws -> MediaFile {
    try JSONDecoder.server.decode(MediaFile.self, from: fixture(name, in: .module))
}

func mediaFile(json: String) throws -> MediaFile {
    try JSONDecoder.server.decode(MediaFile.self, from: Data(json.utf8))
}

@Suite struct MediaFileTests {
    @Test func decodesQualityAndLanguageIDs() throws {
        let file = try mediaFile("episodefile-full")
        #expect(file.qualityID == 7)
        #expect(file.languageIDs == [1, 8])
    }

    @Test func unknownLanguageHasNoID() throws {
        let file = try mediaFile(json: #"{"id":1,"languages":[{"id":0,"name":"Unknown"}]}"#)
        #expect(file.languageIDs == [])
        #expect(file.qualityID == nil)
    }

    @Test func decodesFullEpisodeFile() throws {
        let file = try mediaFile("episodefile-full")
        #expect(file.id == 201)
        #expect(file.size == 3_221_225_472)
        #expect(file.qualityName == "Bluray-1080p")
        #expect(file.relativePath == "Season 01/Show - S01E05-E06 - Title [Bluray-1080p Proper].mkv")
        #expect(file.path?.hasPrefix("/tv/Show/") == true)
        #expect(file.seasonNumber == 1)
        #expect(file.dateAdded == ISO8601DateFormatter().date(from: "2026-11-02T18:04:11Z"))
        #expect(file.releaseGroup == "NTb")
        #expect(file.sceneName == "Show.S01E05E06.1080p.BluRay.x265-NTb")
        #expect(file.edition == nil)
        #expect(file.languages == ["English", "Japanese"])
        #expect(file.customFormats == ["x265", "NTb"])
        #expect(file.customFormatScore == 307)
        #expect(file.revision == FileRevision(version: 2, real: 0, isRepack: false))
        #expect(file.releaseType == .multiEpisode)
        let info = try #require(file.mediaInfo)
        #expect(info.audioChannels == 5.1)
        #expect(info.audioCodec == "EAC3")
        #expect(info.audioBitrate == 640_000)
        #expect(info.audioStreamCount == 2)
        #expect(info.audioLanguages == "English/Japanese")
        #expect(info.videoCodec == "x265")
        #expect(info.videoBitDepth == 10)
        #expect(info.videoBitrate == 4_200_000)
        #expect(info.videoFps == 23.976)
        #expect(info.videoDynamicRange == "HDR")
        #expect(info.videoDynamicRangeType == "HDR10")
        #expect(info.resolution == "1920x1080")
        #expect(info.runTime == "23:40")
        #expect(info.scanType == "Progressive")
        #expect(info.subtitles == "English/Spanish")
    }

    @Test func decodesFullMovieFile() throws {
        let file = try mediaFile("moviefile-full")
        #expect(file.edition == "Director's Cut")
        #expect(file.revision.isRepack)
        #expect(file.releaseType == nil)
        #expect(file.seasonNumber == nil)
        #expect(file.customFormatScore == -20)
        #expect(file.mediaInfo?.videoDynamicRangeType == "DV HDR10")
    }

    @Test func decodesBareFile() throws {
        let file = try mediaFile(json: #"{"id": 9}"#)
        #expect(file.size == 0)
        #expect(file.qualityName == "Unknown")
        #expect(file.languages.isEmpty)
        #expect(file.customFormats.isEmpty)
        #expect(file.customFormatScore == 0)
        #expect(file.revision == FileRevision())
        #expect(file.mediaInfo == nil)
        #expect(file.relativePath == nil)
    }

    @Test func emptyMediaInfoStringsAreNil() throws {
        let file = try mediaFile(json: #"{"id": 9, "mediaInfo": {"videoDynamicRangeType": "", "videoCodec": "x264"}}"#)
        #expect(file.mediaInfo?.videoDynamicRangeType == nil)
        #expect(file.mediaInfo?.videoCodec == "x264")
    }

    @Test func unknownReleaseTypeIsLenient() throws {
        let file = try mediaFile(json: #"{"id": 9, "releaseType": "somethingNew"}"#)
        #expect(file.releaseType == .unknown)
        #expect(FileReleaseType.unknown.title == nil)
        #expect(FileReleaseType.seasonPack.title == "Season Pack")
    }

    @Test func shortInitKeepsDefaults() {
        let file = MediaFile(id: 1, size: 5, qualityName: "HDTV-720p", relativePath: "a.mkv")
        #expect(file.languages.isEmpty)
        #expect(file.mediaInfo == nil)
        #expect(file.revision == FileRevision())
    }

    @Test func unknownLanguageIsDropped() throws {
        let file = try mediaFile(json: #"{"id": 9, "languages": [{"id": 0, "name": "Unknown"}, {"id": 1, "name": "English"}]}"#)
        #expect(file.languages == ["English"])
    }

    @Test func oddDisplayFieldsDoNotFailDecoding() throws {
        let file = try mediaFile(json: #"{"id": 9, "seasonNumber": "x", "customFormatScore": null, "releaseType": 5, "releaseGroup": 7, "sceneName": null, "edition": false}"#)
        #expect(file.seasonNumber == nil)
        #expect(file.customFormatScore == 0)
        #expect(file.releaseType == nil)
        #expect(file.releaseGroup == nil)
        #expect(file.edition == nil)
    }
}
