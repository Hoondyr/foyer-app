import Core
import Foundation
import TestSupport
import Testing
@testable import LibraryManagerCore

func sampleReleases() throws -> [Release] {
    try JSONDecoder.server.decode([Release].self, from: fixture("releases", in: .module))
}

@Suite struct ReleaseDecodingTests {
    @Test func decodesApprovedTorrent() throws {
        let r = try sampleReleases()[0]
        #expect(r.qualityName == "WEBDL-1080p")
        #expect(r.qualityWeight == 1301)
        #expect(r.customFormatScore == 1810)
        #expect(r.customFormats == ["1080p", "DD+ ATMOS"])
        #expect(r.protocol == .torrent)
        #expect(r.seeders == 41)
        #expect(r.leechers == 0)
        #expect(r.languages == ["English"])
        #expect(r.approved && !r.rejected)
        #expect(r.infoUrl?.absoluteString == "https://indexer.example/details/1")
        #expect(r.id == "3_PROWLARR-1")
        #expect(r.episodeCount == 1)
    }

    @Test func decodesStringRejections() throws {
        #expect(try sampleReleases()[1].rejections == ["Quality not wanted in profile", "Size too large"])
    }

    @Test func decodesObjectRejections() throws {
        #expect(try sampleReleases()[2].rejections == ["Not wanted"])
    }

    @Test func decodesSparseUsenetRelease() throws {
        let r = try sampleReleases()[2]
        #expect(r.protocol == .usenet)
        #expect(r.seeders == nil)
        #expect(r.languages.isEmpty)
        #expect(r.customFormats.isEmpty)
        #expect(r.infoUrl == nil)
        #expect(r.customFormatScore == 0)
        #expect(r.qualityWeight == 0)
    }

    @Test func grabSendsGuidAndIndexer() throws {
        let r = try sampleReleases()[0]
        let endpoint = ManagerAPI.grab(r)
        #expect(endpoint.method == .post)
        #expect(endpoint.path == "api/v3/release")
        let body = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(try #require(endpoint.body as? JSONValue)))
        #expect(body == .object(["guid": .string("PROWLARR-1"), "indexerId": .number(3)]))
    }

    @Test func releasesEndpointHasLongTimeout() {
        let endpoint = ManagerAPI.releases([URLQueryItem(name: "movieId", value: "9")])
        #expect(endpoint.path == "api/v3/release")
        #expect(endpoint.timeout == 120)
    }

    @Test func commandIDFromReply() {
        #expect(ManagerAPI.commandID(from: .object(["id": .number(77)])) == 77)
        #expect(ManagerAPI.commandID(from: .null) == nil)
    }

    @Test func decodesCommandStatus() throws {
        let status = try JSONDecoder.server.decode(CommandStatus.self, from: Data(#"{"id":77,"status":"completed","message":"Completed"}"#.utf8))
        #expect(status == CommandStatus(id: 77, state: .completed, message: "Completed"))
        let odd = try JSONDecoder.server.decode(CommandStatus.self, from: Data(#"{"id":1,"status":"weird"}"#.utf8))
        #expect(odd.state == .unknown)
        #expect(ManagerAPI.commandStatus(id: 77).path == "api/v3/command/77")
    }
}
