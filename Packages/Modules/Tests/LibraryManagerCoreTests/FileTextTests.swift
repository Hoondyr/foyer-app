import Core
import Foundation
import Testing
import TestSupport
@testable import LibraryManagerCore

@Suite struct FileTextTests {
    func file(_ revision: FileRevision) -> MediaFile {
        MediaFile(id: 1, size: 1, qualityName: "Bluray-1080p", relativePath: "a.mkv", revision: revision)
    }

    @Test func qualityShowsProperAndRepack() {
        #expect(FileText.quality(file(FileRevision())) == "Bluray-1080p")
        #expect(FileText.quality(file(FileRevision(version: 2))) == "Bluray-1080p · Proper")
        #expect(FileText.quality(file(FileRevision(version: 2, isRepack: true))) == "Bluray-1080p · Repack")
        #expect(FileText.quality(file(FileRevision(isRepack: true))) == "Bluray-1080p · Repack")
    }

    @Test func unknownQualityHasNoRevision() {
        let proper = MediaFile(id: 1, size: 1, qualityName: "Unknown", relativePath: "a.mkv", revision: FileRevision(version: 2))
        let repack = MediaFile(id: 2, size: 1, qualityName: "Unknown", relativePath: "b.mkv", revision: FileRevision(isRepack: true))
        #expect(FileText.quality(proper) == "Unknown")
        #expect(FileText.quality(repack) == "Unknown")
    }

    @Test func scoreIsSigned() {
        #expect(FileText.score(307) == "+307")
        #expect(FileText.score(-20) == "\u{2212}20")
        #expect(FileText.score(0) == "0")
    }

    @Test func episodeRanges() {
        #expect(FileText.episodes([]) == nil)
        #expect(FileText.episodes([5]) == "E5")
        #expect(FileText.episodes([6, 5]) == "E5–E6")
        #expect(FileText.episodes([5, 6, 7]) == "E5–E7")
        #expect(FileText.episodes([1, 3]) == "E1, E3")
    }

    @Test func channels() {
        #expect(FileText.channels(5.1) == "5.1")
        #expect(FileText.channels(2) == "2.0")
        #expect(FileText.channels(7.1) == "7.1")
    }

    @Test func mediaLineForFullInfo() throws {
        let info = try #require(try mediaFile("episodefile-full").mediaInfo)
        #expect(FileText.mediaLine(info) == "x265 · 1920x1080 · HDR10 · EAC3 5.1 · English, Japanese · Subs: English, Spanish · 23:40")
    }

    @Test func mediaLineFallsBackToDynamicRange() {
        #expect(FileText.mediaLine(MediaInfo(videoDynamicRange: "HDR")) == "HDR")
        #expect(FileText.mediaLine(MediaInfo(audioCodec: "AAC")) == "AAC")
        #expect(FileText.mediaLine(MediaInfo(audioChannels: 2)) == "2.0")
    }

    @Test func mediaLineSkipsMissingParts() {
        #expect(FileText.mediaLine(MediaInfo(videoCodec: "x265", runTime: "23:40")) == "x265 · 23:40")
        #expect(FileText.mediaLine(MediaInfo()) == nil)
        #expect(FileText.mediaLine(nil) == nil)
    }

    @Test func bitrates() {
        #expect(FileText.bitrate(4_200_000) == "4.2 Mbps")
        #expect(FileText.bitrate(640_000) == "640 kbps")
    }

    @Test func cardLinesForBareFile() throws {
        let bare = try mediaFile(json: #"{"id": 9}"#)
        #expect(FileText.quality(bare) == "Unknown")
        #expect(FileText.mediaLine(bare.mediaInfo) == nil)
        let rows = FileText.detailRows(bare)
        #expect(rows.allSatisfy { !$0.value.trimmingCharacters(in: .whitespaces).isEmpty })
        #expect(rows.map(\.label).contains("Quality"))
        #expect(!rows.map(\.label).contains("Score"))
        #expect(!rows.map(\.label).contains("Custom Formats"))
    }

    @Test func detailRowsOrder() throws {
        let rows = FileText.detailRows(try mediaFile("episodefile-full"))
        // Custom formats and the score show as chips above these rows, so they aren't rows too.
        #expect(Array(rows.map(\.label).prefix(6)) == ["Path", "Relative Path", "Size", "Added", "Quality", "Release Type"])
        #expect(!rows.map(\.label).contains("Score"))
        #expect(!rows.map(\.label).contains("Custom Formats"))
        #expect(rows.first { $0.label == "Release Type" }?.value == "Multi-Episode")
        #expect(rows.first { $0.label == "Video Bitrate" }?.value == "4.2 Mbps")
        #expect(rows.first { $0.label == "Channels" }?.value == "5.1")
        #expect(rows.last?.label == "Runtime")
    }

    @Test func zeroChannelsAndEmptyDimensionsAreHidden() {
        #expect(FileText.mediaLine(MediaInfo(audioCodec: "AAC", audioChannels: 0)) == "AAC")
        #expect(FileText.mediaLine(MediaInfo(resolution: "0x0", runTime: "0:00")) == nil)
        let file = MediaFile(id: 1, size: 0, qualityName: "q", relativePath: "a", mediaInfo: MediaInfo(resolution: "0x0", runTime: "0:00"))
        let labels = FileText.detailRows(file).map(\.label)
        #expect(!labels.contains("Resolution"))
        #expect(!labels.contains("Runtime"))
        #expect(!labels.contains("Size"))
    }

    @Test func languageListsAreNamedAndDeduplicated() {
        #expect(FileText.languages("eng/eng") == "English")
        #expect(FileText.languages("eng/spa/spa/ger/chi/chi/chi") == "English, Spanish, German, Chinese")
        #expect(FileText.languages("English/Japanese") == "English, Japanese")
        #expect(FileText.languages("") == nil)
        #expect(FileText.languages(nil) == nil)
        #expect(FileText.languages("xyz") == "XYZ")
    }

    @Test func languageListsCanBeShortened() {
        let raw = "eng/eng/ara/cat/cze/dan/ger/gre/spa/spa"
        #expect(FileText.languages(raw, limit: 3) == "English, Arabic, Catalan +5")
        #expect(FileText.languages("eng/fre", limit: 3) == "English, French")
    }

    @Test func cardShortensSubtitlesButDetailsListAll() {
        let info = MediaInfo(subtitles: "eng/ara/cat/cze/dan")
        #expect(FileText.mediaLine(info) == "Subs: English, Arabic, Catalan +2")
        let file = MediaFile(id: 1, size: 1, qualityName: "q", relativePath: "a", mediaInfo: info)
        #expect(FileText.detailRows(file).first { $0.label == "Subtitles" }?.value == "English, Arabic, Catalan, Czech, Danish")
    }
}
