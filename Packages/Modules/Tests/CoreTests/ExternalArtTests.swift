import Foundation
import TestSupport
import Testing
@testable import Core
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private let artistMBID = "f0d1a1a6-0f0b-4a2b-9f5c-1c2d3e4f5a6b"
private let groupMBID = "0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d"

private func mbArtist(_ links: [String]) -> Data {
    let relations = links.map { #"{"type":"free streaming","url":{"resource":"\#($0)"}}"# }.joined(separator: ",")
    return Data(#"{"id":"\#(artistMBID)","name":"X","relations":[\#(relations)]}"#.utf8)
}

private func mbReleases(_ links: [[String]]) -> Data {
    let releases = links.map { release in
        let relations = release.map { #"{"type":"streaming","url":{"resource":"\#($0)"}}"# }.joined(separator: ",")
        return #"{"id":"r","relations":[\#(relations)]}"#
    }.joined(separator: ",")
    return Data(#"{"release-count":2,"releases":[\#(releases)]}"#.utf8)
}

@Suite struct ExternalArtTests {
    @Test func urlRoundTrip() throws {
        let artist = ExternalArt.Ref.artist(artistMBID)
        let album = ExternalArt.Ref.album(groupMBID)
        #expect(ExternalArt.url(for: artist).absoluteString == "foyer-art://deezer/artist/\(artistMBID)")
        #expect(ExternalArt.ref(from: ExternalArt.url(for: artist)) == artist)
        #expect(ExternalArt.ref(from: ExternalArt.url(for: album)) == album)
        #expect(ExternalArt.ref(from: URL(string: "https://deezer/artist/\(artistMBID)")!) == nil)
    }

    @Test func onlyRealMusicBrainzIDsMakeASource() {
        #expect(ExternalArt.source(.artist(artistMBID)) != nil)
        #expect(ExternalArt.source(.artist("The Weeknd")) == nil)
        #expect(ExternalArt.source(.album("")) == nil)
        #expect(ExternalArt.source(.album("../../x")) == nil)
    }

    @Test func findsDeezerArtistLink() {
        let data = mbArtist(["https://open.spotify.com/artist/abc", "https://www.deezer.com/artist/4050205"])
        #expect(ExternalArt.deezerID(in: data, kind: "artist") == 4_050_205)
        #expect(ExternalArt.deezerID(in: mbArtist(["https://deezer.com/en/artist/27"]), kind: "artist") == 27)
        #expect(ExternalArt.deezerID(in: mbArtist(["https://www.deezer.com/album/27"]), kind: "artist") == nil)
        #expect(ExternalArt.deezerID(in: mbArtist([]), kind: "artist") == nil)
    }

    @Test func findsDeezerAlbumLinkOnAnyRelease() {
        let data = mbReleases([["https://music.apple.com/x"], ["http://www.deezer.com/album/302127"]])
        #expect(ExternalArt.deezerID(in: data, kind: "album") == 302_127)
    }

    @Test func readsDeezerImageAndSkipsPlaceholder() {
        let real = Data(#"{"id":27,"picture_big":"https://cdn-images.dzcdn.net/images/artist/abc123/500x500-000000-80-0-0.jpg"}"#.utf8)
        #expect(ExternalArt.deezerImage(in: real, field: "picture_big")?.absoluteString.contains("abc123") == true)
        let placeholder = Data(#"{"id":27,"picture_big":"https://cdn-images.dzcdn.net/images/artist//500x500-000000-80-0-0.jpg"}"#.utf8)
        #expect(ExternalArt.deezerImage(in: placeholder, field: "picture_big") == nil)
        let error = Data(#"{"error":{"type":"DataException","message":"no data","code":800}}"#.utf8)
        #expect(ExternalArt.deezerImage(in: error, field: "cover_big") == nil)
    }
}

@Suite struct AppleArtTests {
    @Test func findsAppleArtistLinkWithoutTheName() throws {
        let data = mbArtist(["https://www.deezer.com/artist/1", "https://music.apple.com/jp/artist/togenashi/1612384021"])
        let apple = try #require(ExternalArt.appleArtist(in: data))
        #expect(apple.storefront == "jp")
        #expect(apple.id == "1612384021")
        #expect(ExternalArt.appleArtist(in: mbArtist(["https://itunes.apple.com/artist/id42"]))?.id == "42")
        #expect(ExternalArt.appleArtist(in: mbArtist(["https://itunes.apple.com/artist/id42"]))?.storefront == "us")
        #expect(ExternalArt.appleArtist(in: mbArtist(["https://music.apple.com/jp/album/x/99"])) == nil)
    }

    @Test func readsPageImageAsSquare() {
        let html = #"<head><meta property="og:title" content="X"><meta property="og:image" content="https://is1-ssl.mzstatic.com/image/thumb/Music/v4/ab/cd/source/1200x630cw.png"></head>"#
        #expect(ExternalArt.appleImage(inPage: html)?.absoluteString == "https://is1-ssl.mzstatic.com/image/thumb/Music/v4/ab/cd/source/500x500bb.jpg")
        let generic = #"<meta property="og:image" content="https://music.apple.com/assets/meta/apple-music.png">"#
        #expect(ExternalArt.appleImage(inPage: generic) == nil)
        #expect(ExternalArt.appleImage(inPage: "<html></html>") == nil)
    }
}

@Suite struct ExternalArtResolverTests {
    let mb = uniqueHost()
    let dz = uniqueHost()
    let suite = "art-\(UUID().uuidString)"

    let apple = uniqueHost()

    func resolver(gap: Duration = .zero) -> ExternalArtResolver {
        ExternalArtResolver(
            session: StubURLProtocol.session(), defaults: UserDefaults(suiteName: suite)!,
            musicBrainz: URL(string: "https://\(mb)/ws/2/")!, deezer: URL(string: "https://\(dz)/")!,
            appleMusic: URL(string: "https://\(apple)/")!, gap: gap
        )
    }

    func serveBoth() {
        StubURLProtocol.register(host: mb) { _ in
            .response(status: 200, body: mbArtist(["https://www.deezer.com/artist/27", "https://music.apple.com/jp/artist/name/77"]))
        }
        StubURLProtocol.register(host: dz) { _ in
            .response(status: 200, body: Data(#"{"id":27,"picture_big":"https://cdn.test/images/artist/md5/500x500.jpg"}"#.utf8))
        }
        StubURLProtocol.register(host: apple) { _ in
            .response(status: 200, body: Data(#"<meta property="og:image" content="https://is1-ssl.mzstatic.com/image/thumb/a/b/1200x630cw.png">"#.utf8))
        }
    }

    @Test func appleFirstByDefault() async throws {
        serveBoth()
        let url = try await resolver().resolve(.artist(artistMBID))
        #expect(url?.absoluteString == "https://is1-ssl.mzstatic.com/image/thumb/a/b/500x500bb.jpg")
        let page = try #require(StubURLProtocol.requests(for: apple).first)
        #expect(page.url?.absoluteString == "https://\(apple)/jp/artist/77")
        #expect(page.value(forHTTPHeaderField: "X-Api-Key") == nil)
        #expect(StubURLProtocol.requests(for: dz).isEmpty)
    }

    @Test func deezerFirstWhenRanked() async throws {
        serveBoth()
        UserDefaults(suiteName: suite)!.set("deezer", forKey: ArtSource.firstKey)
        #expect(try await resolver().resolve(.artist(artistMBID))?.absoluteString == "https://cdn.test/images/artist/md5/500x500.jpg")
        #expect(StubURLProtocol.requests(for: apple).isEmpty)
    }

    @Test func switchedOffSourceIsSkipped() async throws {
        serveBoth()
        UserDefaults(suiteName: suite)!.set(false, forKey: ArtSource.apple.enabledKey)
        #expect(try await resolver().resolve(.artist(artistMBID))?.absoluteString == "https://cdn.test/images/artist/md5/500x500.jpg")
        #expect(StubURLProtocol.requests(for: apple).isEmpty)
    }

    /// A dead Deezer link (Deezer answers "no data") falls through to the next source.
    @Test func deadDeezerLinkFallsThrough() async throws {
        serveBoth()
        StubURLProtocol.register(host: dz) { _ in
            .response(status: 200, body: Data(#"{"error":{"type":"DataException","message":"no data","code":800}}"#.utf8))
        }
        UserDefaults(suiteName: suite)!.set("deezer", forKey: ArtSource.firstKey)
        #expect(try await resolver().resolve(.artist(artistMBID))?.absoluteString == "https://is1-ssl.mzstatic.com/image/thumb/a/b/500x500bb.jpg")
    }

    @Test func activeOrderAndSwitches() {
        let defaults = UserDefaults(suiteName: "order-\(UUID().uuidString)")!
        #expect(ArtSource.active(defaults) == [.apple, .deezer])
        defaults.set("deezer", forKey: ArtSource.firstKey)
        #expect(ArtSource.active(defaults) == [.deezer, .apple])
        defaults.set(false, forKey: ArtSource.deezer.enabledKey)
        #expect(ArtSource.active(defaults) == [.apple])
    }

    @Test func albumsNeverAskApple() async throws {
        StubURLProtocol.register(host: mb) { _ in .response(status: 200, body: mbReleases([["https://music.apple.com/jp/album/x/5"]])) }
        StubURLProtocol.register(host: apple) { _ in .response(status: 200, body: Data()) }
        #expect(try await resolver().resolve(.album(groupMBID)) == nil)
        #expect(StubURLProtocol.requests(for: apple).isEmpty)
    }

    func serveArtist(links: [String] = ["https://www.deezer.com/artist/27"]) {
        StubURLProtocol.register(host: mb) { _ in .response(status: 200, body: mbArtist(links)) }
        StubURLProtocol.register(host: dz) { _ in
            .response(status: 200, body: Data(#"{"id":27,"picture_big":"https://cdn.test/images/artist/md5/500x500.jpg"}"#.utf8))
        }
    }

    @Test func resolvesArtistAndSendsOnlyIDs() async throws {
        serveArtist()
        let url = try await resolver().resolve(.artist(artistMBID))
        #expect(url?.absoluteString == "https://cdn.test/images/artist/md5/500x500.jpg")
        let mbRequest = try #require(StubURLProtocol.requests(for: mb).first)
        #expect(mbRequest.url?.absoluteString == "https://\(mb)/ws/2/artist/\(artistMBID)?inc=url-rels&fmt=json")
        #expect(mbRequest.value(forHTTPHeaderField: "User-Agent") == "Foyer/1.0 (iOS)")
        #expect(mbRequest.value(forHTTPHeaderField: "X-Api-Key") == nil)
        let dzRequest = try #require(StubURLProtocol.requests(for: dz).first)
        #expect(dzRequest.url?.absoluteString == "https://\(dz)/artist/27")
    }

    @Test func resolvesAlbumThroughReleaseGroup() async throws {
        StubURLProtocol.register(host: mb) { _ in .response(status: 200, body: mbReleases([[], ["https://www.deezer.com/album/9"]])) }
        StubURLProtocol.register(host: dz) { _ in
            .response(status: 200, body: Data(#"{"id":9,"cover_big":"https://cdn.test/images/cover/md5/500x500.jpg"}"#.utf8))
        }
        let url = try await resolver().resolve(.album(groupMBID))
        #expect(url?.absoluteString == "https://cdn.test/images/cover/md5/500x500.jpg")
        let mbRequest = try #require(StubURLProtocol.requests(for: mb).first)
        #expect(mbRequest.url?.absoluteString == "https://\(mb)/ws/2/release?release-group=\(groupMBID)&inc=url-rels&fmt=json&limit=100")
        #expect(StubURLProtocol.requests(for: dz).first?.url?.absoluteString == "https://\(dz)/album/9")
    }

    @Test func cachesAcrossResolvers() async throws {
        serveArtist()
        _ = try await resolver().resolve(.artist(artistMBID))
        let again = try await resolver().resolve(.artist(artistMBID))
        #expect(again != nil)
        #expect(StubURLProtocol.requests(for: mb).count == 1)
        #expect(StubURLProtocol.requests(for: dz).count == 1)
    }

    @Test func noDeezerLinkIsRememberedAsNoArt() async throws {
        serveArtist(links: [])
        #expect(try await resolver().resolve(.artist(artistMBID)) == nil)
        #expect(try await resolver().resolve(.artist(artistMBID)) == nil)
        #expect(StubURLProtocol.requests(for: mb).count == 1)
        #expect(StubURLProtocol.requests(for: dz).isEmpty)
    }

    @Test func switchedOffSendsNothing() async throws {
        serveArtist()
        for source in ArtSource.allCases { UserDefaults(suiteName: suite)!.set(false, forKey: source.enabledKey) }
        #expect(try await resolver().resolve(.artist(artistMBID)) == nil)
        #expect(StubURLProtocol.requests(for: mb).isEmpty)
        #expect(StubURLProtocol.requests(for: dz).isEmpty)
    }

    @Test func networkFailureIsNotCached() async throws {
        StubURLProtocol.register(host: mb) { _ in .response(status: 503, body: Data()) }
        await #expect(throws: (any Error).self) { try await resolver().resolve(.artist(artistMBID)) }
        serveArtist()
        #expect(try await resolver().resolve(.artist(artistMBID)) != nil)
    }

    /// A reply that isn't JSON (a bot check page, a proxy error) is a failure to retry, not "no art".
    @Test func nonJSONReplyIsNotCachedAsNoArt() async throws {
        StubURLProtocol.register(host: mb) { _ in .response(status: 200, body: Data("<html>Verifying your browser</html>".utf8)) }
        await #expect(throws: (any Error).self) { try await resolver().resolve(.artist(artistMBID)) }
        serveArtist()
        #expect(try await resolver().resolve(.artist(artistMBID)) != nil)
    }

    @Test func deezerQuotaErrorIsRetried() async throws {
        StubURLProtocol.register(host: mb) { _ in .response(status: 200, body: mbArtist(["https://www.deezer.com/artist/27"])) }
        StubURLProtocol.register(host: dz) { _ in
            .response(status: 200, body: Data(#"{"error":{"type":"Exception","message":"Quota limit exceeded","code":4}}"#.utf8))
        }
        await #expect(throws: (any Error).self) { try await resolver().resolve(.artist(artistMBID)) }
    }

    @Test func clearingTheCacheLooksUpAgain() async throws {
        serveArtist(links: [])
        let first = resolver()
        #expect(try await first.resolve(.artist(artistMBID)) == nil)
        await first.clearCache()
        serveArtist()
        #expect(try await resolver().resolve(.artist(artistMBID)) != nil)
    }

    @Test func spacesMusicBrainzRequests() async throws {
        serveArtist()
        let resolver = resolver(gap: .milliseconds(300))
        let start = ContinuousClock.now
        async let first = resolver.resolve(.artist(artistMBID))
        async let second = resolver.resolve(.artist("1a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d"))
        _ = try await (first, second)
        #expect(ContinuousClock.now - start >= .milliseconds(300))
        #expect(StubURLProtocol.requests(for: mb).count == 2)
    }
}
