import Core
import Foundation
import Testing
import TestSupport
@testable import LibraryManagerCore

@Suite struct MediaTagTests {
    @Test func normalizesLabel() {
        #expect(TagLabel.normalized("  Kids TV ") == "kids-tv")
        #expect(TagLabel.normalized("a   b") == "a-b")
    }

    @Test func existingTagIsReusedNotCreated() {
        let tags = [MediaTag(id: 3, label: "kids-tv"), MediaTag(id: 4, label: "4k")]
        #expect(TagLabel.match("Kids TV", in: tags)?.id == 3)
        #expect(TagLabel.match("new", in: tags) == nil)
    }
}

@Suite struct FolderPathTests {
    @Test func splitsUnderLongestRoot() {
        #expect(FolderPath.split("/tv/anime/Show", roots: ["/tv", "/tv/anime"]) == FolderPath(root: "/tv/anime", folder: "Show"))
    }

    @Test func rootWithTrailingSlash() {
        let path = FolderPath.split("/tv/Show", roots: ["/tv/"])
        #expect(path.folder == "Show")
        #expect(path.joined == "/tv/Show")
    }

    @Test func pathOutsideRootsSplitsAtParent() {
        #expect(FolderPath.split("/media/x/Show", roots: ["/tv"]) == FolderPath(root: "/media/x", folder: "Show"))
    }

    @Test func similarPrefixIsNotARoot() {
        #expect(FolderPath.split("/tv2/Show", roots: ["/tv"]) == FolderPath(root: "/tv2", folder: "Show"))
    }

    @Test func windowsRootJoinsWithBackslash() {
        #expect(FolderPath(root: "D:\\TV", folder: "Show").joined == "D:\\TV\\Show")
        #expect(FolderPath(root: "D:\\TV\\", folder: "Show").joined == "D:\\TV\\Show")
        #expect(FolderPath.split("D:\\TV\\Show", roots: ["D:\\TV\\"]).folder == "Show")
    }

    @Test func windowsDriveRootJoinsWithBackslash() {
        #expect(FolderPath(root: "D:\\", folder: "Movie").joined == "D:\\Movie")
        #expect(FolderPath.split("D:\\Show", roots: []).joined == "D:\\Show")
        #expect(FolderPath.split("D:\\Show", roots: ["D:\\"]).joined == "D:\\Show")
    }

    @Test func emptyFolderIsIncomplete() {
        #expect(!FolderPath(root: "/tv", folder: "").isComplete)
        #expect(!FolderPath(root: "/tv", folder: "  ").isComplete)
        #expect(FolderPath(root: "/tv", folder: "Show").isComplete)
    }

    @Test func splitThenJoinKeepsPath() {
        for path in ["/tv/Show", "/media/x/Show", "D:\\TV\\Show"] {
            #expect(FolderPath.split(path, roots: ["/tv", "D:\\TV"]).joined == path)
        }
    }
}

@Suite struct TagAPITests {
    let host = uniqueHost()
    var client: HTTPClient { HTTPClient(session: StubURLProtocol.session()) }
    var connection: Connection { Connection(baseURL: URL(string: "https://\(host)/")!, apiKey: "k") }

    @Test func listsTags() async throws {
        StubURLProtocol.route(host: host, ["GET /api/v3/tag": .json(Data(#"[{"id":1,"label":"kids"}]"#.utf8))])
        let tags = try await client.send(ManagerAPI.tags(), on: connection)
        #expect(tags == [MediaTag(id: 1, label: "kids")])
    }

    @Test func createsTag() async throws {
        StubURLProtocol.route(host: host, ["POST /api/v3/tag": .json(Data(#"{"id":9,"label":"kids-tv"}"#.utf8), status: 201)])
        let tag = try await client.send(ManagerAPI.createTag(label: "kids-tv"), on: connection)
        #expect(tag.id == 9)
        let body = try JSONDecoder().decode(JSONValue.self, from: try #require(StubURLProtocol.lastBody(host: host, "POST /api/v3/tag")))
        #expect(body == .object(["label": .string("kids-tv")]))
    }

    @Test func patchSendsQueryOnPutOnly() async throws {
        StubURLProtocol.route(host: host, [
            "GET /api/v3/series/1": .json(Data(#"{"id":1,"path":"/tv/a"}"#.utf8)),
            "PUT /api/v3/series/1": .json(Data("{}".utf8), status: 202),
        ])
        try await client.patch("api/v3/series/1", query: [URLQueryItem(name: "moveFiles", value: "true")], on: connection) { $0["path"] = .string("/tv/b") }
        let requests = StubURLProtocol.requests(for: host)
        #expect(requests.first?.url?.query == nil)
        #expect(requests.last?.httpMethod == "PUT")
        #expect(requests.last?.url?.query == "moveFiles=true")
    }
}
