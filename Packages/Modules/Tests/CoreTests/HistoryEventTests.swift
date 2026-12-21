import Foundation
import Testing
@testable import Core

@Suite struct HistoryEventTests {
    @Test func mapsEveryServerValue() {
        let cases: [(String, HistoryEvent)] = [
            ("grabbed", .grabbed),
            ("seriesFolderImported", .imported),
            ("downloadFolderImported", .imported),
            ("movieFolderImported", .imported),
            ("downloadFailed", .downloadFailed),
            ("episodeFileDeleted", .fileDeleted),
            ("movieFileDeleted", .fileDeleted),
            ("episodeFileRenamed", .fileRenamed),
            ("movieFileRenamed", .fileRenamed),
            ("downloadIgnored", .ignored),
            ("unknown", .unknown),
            ("GRABBED", .grabbed),
        ]
        for (value, event) in cases {
            #expect(HistoryEvent(serverValue: value, reason: nil) == event, "\(value)")
        }
    }

    @Test func missingFromDiskIsFileMissing() {
        #expect(HistoryEvent(serverValue: "episodeFileDeleted", reason: "MissingFromDisk") == .fileMissing)
        #expect(HistoryEvent(serverValue: "movieFileDeleted", reason: "MissingFromDisk") == .fileMissing)
        #expect(HistoryEvent(serverValue: "movieFileDeleted", reason: "Manual") == .fileDeleted)
    }

    @Test func unknownValueIsUnknown() {
        #expect(HistoryEvent(serverValue: "somethingNew", reason: nil) == .unknown)
    }

    @Test func onlyGrabsCanBeMarkedFailed() {
        #expect(HistoryEvent.allCases.filter(\.canMarkFailed) == [.grabbed])
    }

    @Test func labels() {
        #expect(HistoryEvent.allCases.map(\.label) == [
            "Grabbed", "Imported", "Download Failed", "File Deleted", "File Missing", "File Renamed", "Ignored",
            "Import Incomplete", "File Retagged", "Unknown",
        ])
        #expect(HistoryFilter.allCases.map(\.title) == ["All", "Grabbed", "Imported", "Failed", "Deleted", "Renamed", "Ignored"])
    }
}

@Suite struct LidarrHistoryEventTests {
    @Test func lidarrNames() {
        let cases: [(String, HistoryEvent)] = [
            ("trackFileImported", .imported),
            ("artistFolderImported", .imported),
            ("downloadImported", .imported),
            ("trackFileDeleted", .fileDeleted),
            ("trackFileRenamed", .fileRenamed),
            ("albumImportIncomplete", .importIncomplete),
            ("trackFileRetagged", .retagged),
            ("downloadIgnored", .ignored),
            ("downloadFailed", .downloadFailed),
        ]
        for (value, event) in cases {
            #expect(HistoryEvent(serverValue: value, reason: nil) == event, "\(value)")
        }
        #expect(HistoryEvent(serverValue: "trackFileDeleted", reason: "MissingFromDisk") == .fileMissing)
    }

    @Test func newLabels() {
        #expect(HistoryEvent.importIncomplete.label == "Import Incomplete")
        #expect(HistoryEvent.retagged.label == "File Retagged")
        #expect(!HistoryEvent.importIncomplete.canMarkFailed)
    }
}
