import Core
import Foundation
import Testing
@testable import LibraryManagerCore

/// Arr guide Step 0: shared endpoints default to v3 (Sonarr, Radarr) and speak v1 for Lidarr.
@Suite struct APIVersionTests {
    @Test func v3IsDefault() {
        #expect(ManagerAPI.systemStatus().path == "api/v3/system/status")
        #expect(ManagerAPI.command(.object([:])).path == "api/v3/command")
        #expect(ManagerAPI.editor("series", .null).path == "api/v3/series/editor")
        #expect(ManagerAPI.deleteEditor("movie", .null).path == "api/v3/movie/editor")
        #expect(ManagerAPI.tags().path == "api/v3/tag")
    }

    @Test func v1Paths() {
        #expect(ManagerAPI.systemStatus(version: .v1).path == "api/v1/system/status")
        #expect(ManagerAPI.qualityProfiles(version: .v1).path == "api/v1/qualityprofile")
        #expect(ManagerAPI.rootFolders(version: .v1).path == "api/v1/rootfolder")
        #expect(ManagerAPI.tags(version: .v1).path == "api/v1/tag")
        #expect(ManagerAPI.createTag(label: "x", version: .v1).path == "api/v1/tag")
        #expect(ManagerAPI.command(.object([:]), version: .v1).path == "api/v1/command")
        #expect(ManagerAPI.commandStatus(id: 9, version: .v1).path == "api/v1/command/9")
        #expect(ManagerAPI.deleteQueueItem(id: 4, blocklist: false, version: .v1).path == "api/v1/queue/4")
        #expect(ManagerAPI.markHistoryFailed(id: 2, version: .v1).path == "api/v1/history/failed/2")
        #expect(ManagerAPI.releases([], version: .v1).path == "api/v1/release")
        #expect(ManagerAPI.qualityDefinitions(version: .v1).path == "api/v1/qualitydefinition")
        #expect(ManagerAPI.fileSystem(path: "/", version: .v1).path == "api/v1/filesystem")
        #expect(ManagerAPI.reprocess([], version: .v1).path == "api/v1/manualimport")
        #expect(ManagerAPI.manualImportFiles(.folder("/d"), version: .v1).path == "api/v1/manualimport")
        #expect(ManagerAPI.editor("artist", .null, version: .v1).path == "api/v1/artist/editor")
        #expect(ManagerAPI.deleteEditor("artist", .null, version: .v1).path == "api/v1/artist/editor")
    }

    @Test func prefixes() {
        #expect(APIVersion.v1.prefix == "api/v1")
        #expect(APIVersion.v3.prefix == "api/v3")
    }

    @Test func trackFileResource() {
        #expect(FileResource.trackFile.path == "api/v1/trackfile")
        #expect(FileResource.trackFile.bulkKey == "trackFileIds")
        #expect(FileResource.episodeFile.path == "api/v3/episodefile")
    }
}
