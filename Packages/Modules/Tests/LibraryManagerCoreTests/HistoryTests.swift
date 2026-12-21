import Core
import Foundation
import Testing
import TestSupport
@testable import LibraryManagerCore

@Suite struct HistoryTests {
    func fields(_ name: String) throws -> HistoryFields {
        try JSONDecoder.server.decode(HistoryFields.self, from: try fixture(name, in: .module))
    }

    let instance = ServiceInstance(kindID: "sonarr", name: "Home", baseURL: URL(string: "http://sonarr.test/")!)

    @Test func decodesPagedRecords() throws {
        let record = try String(decoding: fixture("history-record", in: .module), as: UTF8.self)
        let json = #"{"page": 2, "pageSize": 50, "sortKey": "date", "totalRecords": 123, "records": [\#(record)]}"#
        let paged = try JSONDecoder.server.decode(PagedRecords<HistoryFields>.self, from: Data(json.utf8))
        #expect(paged.page == 2)
        #expect(paged.pageSize == 50)
        #expect(paged.totalRecords == 123)
        #expect(paged.records.map(\.id) == [12])
    }

    @Test func pagedWithoutRecordsIsEmpty() throws {
        let paged = try JSONDecoder.server.decode(PagedRecords<HistoryFields>.self, from: Data(#"{"page": 1, "pageSize": 50, "totalRecords": 0}"#.utf8))
        #expect(paged.records.isEmpty)
    }

    @Test func decodesGrabFields() throws {
        let grab = try fields("history-record")
        #expect(grab.id == 12)
        #expect(grab.eventType == "grabbed")
        #expect(grab.sourceTitle == "The.Expanse.S01E05.1080p.WEB-DL-GROUP")
        #expect(grab.qualityName == "WEBDL-1080p")
        #expect(grab.downloadID == "ABC123")
        #expect(grab.data["indexer"] == "NZBgeek (Prowlarr)")
        #expect(abs(grab.date.timeIntervalSince1970 - 1_796_120_130.123) < 0.01)
    }

    @Test func decodesSparseRecord() throws {
        let sparse = try fields("history-sparse")
        #expect(sparse.qualityName == nil)
        #expect(sparse.sourceTitle == "")
        #expect(sparse.downloadID == nil)
        #expect(sparse.data == ["message": "Something happened", "reason": ""])
        let item = historyItem(sparse, instance: instance, mediaTitle: "Show", episode: nil, mediaID: nil)
        #expect(item.event == .unknown)
        #expect(item.details == [HistoryDetail(label: "Message", value: "Something happened")])
    }

    @Test func rowsOrderAndLabels() throws {
        let rows = HistoryDetails.rows(try fields("history-record").data)
        #expect(rows.map(\.label) == [
            "Indexer", "Release Group", "Download Client", "Protocol", "Size", "Age", "Published",
            "Custom Format Score", "Release Type", "Download URL", "Info URL", "GUID",
            "Indexer Flags", "Release Source", "Series Match Type",
        ])
        let values = Dictionary(rows.map { ($0.label, $0.value) }, uniquingKeysWith: { a, _ in a })
        #expect(values["Download Client"] == "SAB Home")
        #expect(values["Protocol"] == "Usenet")
        #expect(values["Age"] == "12 days")
        #expect(values["Custom Format Score"] == "+307")
    }

    @Test func clientTypeShownWithoutName() {
        let rows = HistoryDetails.rows(["downloadClient": "qBittorrent", "protocol": "torrent"])
        #expect(rows == [HistoryDetail(label: "Download Client", value: "qBittorrent"), HistoryDetail(label: "Protocol", value: "Torrent")])
    }

    @Test func unknownKeysHumanised() {
        #expect(HistoryDetails.rows(["seriesMatchType": "Title"]) == [HistoryDetail(label: "Series Match Type", value: "Title")])
        #expect(HistoryDetails.rows(["age": "1"]) == [HistoryDetail(label: "Age", value: "1 day")])
    }

    @Test func sizeIsFormatted() {
        #expect(HistoryDetails.rows(["size": "1073741824"]) == [
            HistoryDetail(label: "Size", value: Int64(1_073_741_824).formatted(.byteCount(style: .file))),
        ])
    }

    @Test func sourceIsIndexerForGrabsClientOtherwise() {
        let data = ["indexer": "Geek", "downloadClient": "SABnzbd", "downloadClientName": "SAB Home"]
        #expect(HistoryDetails.source(event: .grabbed, data: data) == "Geek")
        #expect(HistoryDetails.source(event: .imported, data: data) == "SAB Home")
        #expect(HistoryDetails.source(event: .imported, data: ["downloadClient": "SABnzbd"]) == "SABnzbd")
        #expect(HistoryDetails.source(event: .fileDeleted, data: [:]) == nil)
        #expect(HistoryDetails.source(event: .grabbed, data: ["indexer": ""]) == nil)
    }

    @Test func historyItemBuildsIdEventAndSource() throws {
        let item = historyItem(try fields("history-record"), instance: instance, mediaTitle: "The Expanse", episode: "S01E05 · Home", mediaID: 7)
        #expect(item.id == "sonarr-\(instance.id.uuidString.lowercased())-h-12")
        #expect(item.serverID == 12)
        #expect(item.event == .grabbed)
        #expect(item.source == "NZBgeek (Prowlarr)")
        #expect(item.quality == "WEBDL-1080p")
        #expect(item.mediaTitle == "The Expanse")
        #expect(item.episode == "S01E05 · Home")
        #expect(item.mediaID == 7)
        #expect(item.instanceID == instance.id)
        #expect(item.kindID == "sonarr")
    }

    @Test func missingReasonMakesFileMissing() throws {
        var deleted = try fields("history-sparse")
        deleted.eventType = "episodeFileDeleted"
        deleted.data = ["reason": "MissingFromDisk"]
        #expect(historyItem(deleted, instance: instance, mediaTitle: "", episode: nil, mediaID: nil).event == .fileMissing)
    }

    @Test func markFailedEndpoint() {
        let endpoint = ManagerAPI.markHistoryFailed(id: 12)
        #expect(endpoint.method == .post)
        #expect(endpoint.path == "api/v3/history/failed/12")
    }
}
