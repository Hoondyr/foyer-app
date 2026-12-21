import Core
import Foundation
import Testing
@testable import LibraryManagerCore

/// Servers behind a URL base return cover paths that already include it.
@Suite struct CoverImagesSubpathTests {
    @Test func pathIncludingURLBaseIsNotDoubled() throws {
        let connection = Connection(baseURL: URL(string: "https://h/sonarr/")!, apiKey: "k")
        let images = [MediaImage(coverType: .poster, url: "/sonarr/MediaCover/12/poster.jpg?lastWrite=1", remoteUrl: nil)]
        let source = try #require(CoverImages.source(images, type: .poster, connection: connection))
        #expect(source.url.absoluteString == "https://h/sonarr/api/v3/mediacover/12/poster.jpg?lastWrite=1")
        #expect(source.headers == ["X-Api-Key": "k"])
    }

    @Test func rootBaseKeepsHostAndPort() throws {
        let connection = Connection(baseURL: URL(string: "http://192.168.1.5:8989")!, apiKey: "k")
        let images = [MediaImage(coverType: .poster, url: "/MediaCover/1/poster.jpg", remoteUrl: nil)]
        let source = try #require(CoverImages.source(images, type: .poster, connection: connection))
        #expect(source.url.absoluteString == "http://192.168.1.5:8989/api/v3/mediacover/1/poster.jpg")
    }

    @Test func absoluteURLOnAnotherHostGetsNoAPIKey() throws {
        let connection = Connection(baseURL: URL(string: "https://h/")!, apiKey: "k")
        let images = [MediaImage(coverType: .poster, url: "https://cdn.example.com/p.jpg", remoteUrl: nil)]
        let source = try #require(CoverImages.source(images, type: .poster, connection: connection))
        #expect(source.url.absoluteString == "https://cdn.example.com/p.jpg")
        #expect(source.headers.isEmpty)
    }

    @Test func otherServerPathsAreLeftAlone() throws {
        let connection = Connection(baseURL: URL(string: "https://h/")!, apiKey: "k")
        let images = [MediaImage(coverType: .poster, url: "/images/p.jpg", remoteUrl: nil)]
        let source = try #require(CoverImages.source(images, type: .poster, connection: connection))
        #expect(source.url.absoluteString == "https://h/images/p.jpg")
    }
}
