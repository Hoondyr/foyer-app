import Core
import Foundation
import TestSupport
import Testing
@testable import LibraryManagerCore

/// Lidarr's track files and rename previews read through the shared pieces.
@Suite struct LidarrSharedFileTests {
    func files() throws -> [MediaFile] {
        try JSONDecoder.server.decode([MediaFile].self, from: fixture("trackfile", in: .module))
    }

    @Test func decodesTrackFile() throws {
        let files = try files()
        #expect(files.map(\.id) == [11, 12])
        let file = files[0]
        #expect(file.size == 31_457_280)
        #expect(file.qualityName == "FLAC")
        #expect(file.releaseGroup == "GRP")
        #expect(file.sceneName == nil)
        #expect(file.languages.isEmpty)
        let info = try #require(file.mediaInfo)
        #expect(info.audioBitrateText == "1411 kbps")
        #expect(info.audioBits == "16bit")
        #expect(info.audioSampleRate == "44.1kHz")
        #expect(info.audioChannels == 2)
        #expect(files[1].mediaInfo == nil)
        #expect(files[1].revision.version == 2)
    }

    @Test func audioMediaLine() throws {
        #expect(FileText.mediaLine(try files()[0].mediaInfo) == "FLAC 2.0 · 1411 kbps · 16bit · 44.1kHz")
    }

    @Test func zeroAudioValuesAreHidden() throws {
        let json = #"{"audioBitRate":"0 kbps","audioBits":"0bit","audioSampleRate":"0kHz","audioCodec":"MP3"}"#
        let info = try JSONDecoder.server.decode(MediaInfo.self, from: Data(json.utf8))
        #expect(info.audioBitrateText == nil)
        #expect(info.audioBits == nil)
        #expect(info.audioSampleRate == nil)
        #expect(FileText.mediaLine(info) == "MP3")
    }

    @Test func audioDetailRows() throws {
        let rows = FileText.detailRows(try files()[0])
        let values = Dictionary(rows.map { ($0.label, $0.value) }, uniquingKeysWith: { first, _ in first })
        #expect(values["Audio Bitrate"] == "1411 kbps")
        #expect(values["Audio Bit Depth"] == "16bit")
        #expect(values["Sample Rate"] == "44.1kHz")
    }

    @Test func renameDecodesTrackFileId() throws {
        let json = #"[{"artistId":3,"albumId":7,"trackNumbers":[1],"trackFileId":11,"existingPath":"Rainbow/01.flac","newPath":"Rainbow/01 - Bastards.flac"}]"#
        let previews = try JSONDecoder().decode([RenamePreview].self, from: Data(json.utf8))
        #expect(previews == [RenamePreview(id: 11, existingPath: "Rainbow/01.flac", newPath: "Rainbow/01 - Bastards.flac")])
    }
}
