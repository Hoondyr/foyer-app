import Core
import Foundation
import Testing
@testable import LibraryManagerCore

@Suite struct CoverImagesTests {
    let connection = Connection(baseURL: URL(string: "https://h/sonarr/")!, apiKey: "k")

    @Test func prefersLocalURLWithApiKeyHeader() throws {
        let images = [MediaImage(coverType: .poster, url: "/MediaCover/1/poster.jpg?lastWrite=1", remoteUrl: URL(string: "https://r/p.jpg"))]
        let source = try #require(CoverImages.source(images, type: .poster, connection: connection))
        #expect(source.url.absoluteString == "https://h/sonarr/api/v3/mediacover/1/poster.jpg?lastWrite=1")
        #expect(source.headers == ["X-Api-Key": "k"])
    }

    @Test func fallsBackToRemoteURL() throws {
        let images = [MediaImage(coverType: .poster, url: nil, remoteUrl: URL(string: "https://r/p.jpg"))]
        let source = try #require(CoverImages.source(images, type: .poster, connection: connection))
        #expect(source.url.absoluteString == "https://r/p.jpg")
        #expect(source.headers.isEmpty)
    }

    /// Lidarr (and the others) set the local path even when the download failed, so the
    /// server answers 404; the public copy is the way out.
    @Test func localSourceFallsBackToRemote() throws {
        let images = [MediaImage(coverType: .poster, url: "/MediaCover/1/poster.jpg", remoteUrl: URL(string: "https://r/p.jpg"))]
        let source = try #require(CoverImages.source(images, type: .poster, connection: connection))
        #expect(source.fallbacks == [ImageSource(url: URL(string: "https://r/p.jpg")!)])
    }

    @Test func noFallbackWithoutRemote() throws {
        let images = [MediaImage(coverType: .poster, url: "/MediaCover/1/poster.jpg", remoteUrl: nil)]
        let source = try #require(CoverImages.source(images, type: .poster, connection: connection))
        #expect(source.fallbacks.isEmpty)
    }

    /// The server keeps smaller copies ("poster-500.jpg"), the ones its web UI shows, and
    /// answers with the full one when it has none, so only the remote copy follows.
    @Test func resizedCopyThenRemote() throws {
        let images = [MediaImage(coverType: .poster, url: "/MediaCover/1/poster.jpg?lastWrite=1", remoteUrl: URL(string: "https://r/p.jpg"))]
        let source = try #require(CoverImages.source(images, type: .poster, connection: connection, resizedHeight: 500))
        #expect(source.url.absoluteString == "https://h/sonarr/api/v3/mediacover/1/poster-500.jpg?lastWrite=1")
        #expect(source.headers == ["X-Api-Key": "k"])
        #expect(source.fallbacks.map(\.url.absoluteString) == ["https://r/p.jpg"])
    }

    /// Library rows, grid cards and Home's posters ask for the 500 pixel copy, not the full poster.
    @Test func smallPosterAsksForTheSmallCopy() throws {
        let images = [MediaImage(coverType: .poster, url: "/MediaCover/1/poster.jpg?lastWrite=1", remoteUrl: URL(string: "https://r/p.jpg"))]
        let source = try #require(CoverImages.smallPoster(images, connection: connection))
        #expect(CoverImages.smallHeight == 500)
        #expect(source.url.absoluteString == "https://h/sonarr/api/v3/mediacover/1/poster-500.jpg?lastWrite=1")
        #expect(source.fallbacks.map(\.url.absoluteString) == ["https://r/p.jpg"])
    }

    @Test func resizedIgnoredForRemoteOnly() throws {
        let images = [MediaImage(coverType: .poster, url: nil, remoteUrl: URL(string: "https://r/p.jpg"))]
        let source = try #require(CoverImages.source(images, type: .poster, connection: connection, resizedHeight: 500))
        #expect(source.url.absoluteString == "https://r/p.jpg")
        #expect(source.fallbacks.isEmpty)
    }

    @Test func returnsNilWhenNoImageOfType() {
        let images = [MediaImage(coverType: .fanart, url: "/f.jpg", remoteUrl: nil)]
        #expect(CoverImages.source(images, type: .poster, connection: connection) == nil)
    }

    @Test func unknownCoverTypeDecodes() throws {
        let image = try JSONDecoder().decode(MediaImage.self, from: Data(#"{"coverType":"clearlogo","url":"/x.png"}"#.utf8))
        #expect(image.coverType == .unknown)
    }
}

/// Lidarr keeps artist covers under `MediaCover/{id}` and album covers under `MediaCover/Albums/{id}`,
/// and serves both through `api/v1/mediacover/artist|album/{id}`.
@Suite struct LidarrCoverImagesTests {
    let connection = Connection(baseURL: URL(string: "https://h/lidarr/")!, apiKey: "k")

    @Test func lidarrArtistCoverPath() {
        #expect(CoverImages.apiPath("/MediaCover/3/poster.jpg", version: .v1) == "api/v1/mediacover/artist/3/poster.jpg")
    }

    @Test func lidarrAlbumCoverPath() {
        #expect(CoverImages.apiPath("/MediaCover/Albums/7/cover.jpg", version: .v1) == "api/v1/mediacover/album/7/cover.jpg")
    }

    @Test func v3PathUnchanged() {
        #expect(CoverImages.apiPath("/MediaCover/12/poster.jpg", version: .v3) == "api/v3/mediacover/12/poster.jpg")
        #expect(CoverImages.apiPath("/MediaCover/12/poster.jpg") == "api/v3/mediacover/12/poster.jpg")
    }

    @Test func lidarrCoverUnderURLBase() throws {
        let images = [MediaImage(coverType: .cover, url: "/lidarr/MediaCover/Albums/7/cover.jpg?lastWrite=2", remoteUrl: nil)]
        let source = try #require(CoverImages.source(images, type: .cover, connection: connection, version: .v1))
        #expect(source.url.absoluteString == "https://h/lidarr/api/v1/mediacover/album/7/cover.jpg?lastWrite=2")
        #expect(source.headers == ["X-Api-Key": "k"])
    }

    @Test func decodesLidarrTypes() throws {
        for (raw, type) in [("cover", CoverType.cover), ("disc", .disc), ("logo", .logo), ("clearlogo", .unknown)] {
            let image = try JSONDecoder().decode(MediaImage.self, from: Data(#"{"coverType":"\#(raw)","url":"/x.jpg"}"#.utf8))
            #expect(image.coverType == type, "\(raw)")
        }
    }
}
