import Core
import Foundation
import TestSupport
import Testing
import UIKit
@testable import SharedUI

@Suite struct ImageLoaderTests {
    let host = uniqueHost()
    var source: ImageSource { ImageSource(url: URL(string: "https://\(host)/MediaCover/1/poster.jpg")!, headers: ["X-Api-Key": "k"]) }

    static let posterPNG: Data = {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 1200, height: 1800), format: format).pngData { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1200, height: 1800))
        }
    }()

    func servePoster(delay: Duration = .zero) {
        StubURLProtocol.register(host: host) { _ in
            if delay > .zero { Thread.sleep(forTimeInterval: 0.2) }
            return .response(status: 200, body: Self.posterPNG, headers: ["Content-Type": "image/png"])
        }
    }

    /// Poster requests carry the server's key, so a redirect elsewhere must drop it.
    @Test func sessionGuardsRedirects() {
        #expect(ImageLoader.makeSession().delegate is RedirectGuard)
    }

    @Test func deduplicatesConcurrentRequests() async throws {
        servePoster(delay: .milliseconds(200))
        let loader = ImageLoader(session: StubURLProtocol.session())
        let source = source
        try await withThrowingTaskGroup(of: UIImage.self) { group in
            for _ in 0..<10 {
                group.addTask { try await loader.image(for: source, maxPixelSize: 300) }
            }
            for try await _ in group {}
        }
        #expect(StubURLProtocol.requests(for: host).count == 1)
    }

    @Test func cachesInMemory() async throws {
        servePoster()
        let loader = ImageLoader(session: StubURLProtocol.session())
        _ = try await loader.image(for: source, maxPixelSize: 300)
        _ = try await loader.image(for: source, maxPixelSize: 300)
        #expect(StubURLProtocol.requests(for: host).count == 1)
    }

    @Test func downsamplesToTarget() async throws {
        servePoster()
        let loader = ImageLoader(session: StubURLProtocol.session())
        let image = try await loader.image(for: source, maxPixelSize: 300)
        let cgImage = try #require(image.cgImage)
        #expect(max(cgImage.width, cgImage.height) <= 300)
        #expect(max(cgImage.width, cgImage.height) >= 290)
    }

    @Test func sendsSourceHeaders() async throws {
        servePoster()
        let loader = ImageLoader(session: StubURLProtocol.session())
        _ = try await loader.image(for: source, maxPixelSize: 300)
        #expect(StubURLProtocol.requests(for: host).first?.value(forHTTPHeaderField: "X-Api-Key") == "k")
    }

    @Test func httpErrorThrows() async {
        StubURLProtocol.register(host: host) { _ in .response(status: 404, body: Data()) }
        let loader = ImageLoader(session: StubURLProtocol.session())
        await #expect(throws: (any Error).self) { try await loader.image(for: source, maxPixelSize: 300) }
    }

    @Test func failedLoadIsRetriedNextTime() async throws {
        StubURLProtocol.register(host: host) { _ in .response(status: 500, body: Data()) }
        let loader = ImageLoader(session: StubURLProtocol.session())
        _ = try? await loader.image(for: source, maxPixelSize: 300)
        servePoster()
        _ = try await loader.image(for: source, maxPixelSize: 300)
        #expect(StubURLProtocol.requests(for: host).count == 1) // register() reset the log; the retry hit the network
    }
    @Test func triesFallbackWhenPrimaryFails() async throws {
        let remoteHost = uniqueHost()
        StubURLProtocol.register(host: host) { _ in .response(status: 404, body: Data()) }
        StubURLProtocol.register(host: remoteHost) { _ in
            .response(status: 200, body: Self.posterPNG, headers: ["Content-Type": "image/png"])
        }
        let remote = ImageSource(url: URL(string: "https://\(remoteHost)/p.jpg")!)
        let chained = ImageSource(url: source.url, headers: source.headers, fallbacks: [remote])
        let loader = ImageLoader(session: StubURLProtocol.session())
        _ = try await loader.image(for: chained, maxPixelSize: 300)
        #expect(StubURLProtocol.requests(for: host).count == 1)
        #expect(StubURLProtocol.requests(for: remoteHost).count == 1)
        // The server's key never goes to the public host.
        #expect(StubURLProtocol.requests(for: remoteHost).first?.value(forHTTPHeaderField: "X-Api-Key") == nil)
    }

    @Test func deezerLookupIsTriedLastWithoutServerHeaders() async throws {
        let mb = uniqueHost(), dz = uniqueHost(), cdn = uniqueHost()
        let mbid = "f0d1a1a6-0f0b-4a2b-9f5c-1c2d3e4f5a6b"
        StubURLProtocol.register(host: host) { _ in .response(status: 404, body: Data()) }
        StubURLProtocol.register(host: mb) { _ in
            .response(status: 200, body: Data(#"{"relations":[{"url":{"resource":"https://www.deezer.com/artist/27"}}]}"#.utf8))
        }
        StubURLProtocol.register(host: dz) { _ in
            .response(status: 200, body: Data(#"{"id":27,"picture_big":"https://\#(cdn)/images/artist/md5/500x500.jpg"}"#.utf8))
        }
        StubURLProtocol.register(host: cdn) { _ in
            .response(status: 200, body: Self.posterPNG, headers: ["Content-Type": "image/png"])
        }
        let art = ExternalArtResolver(
            session: StubURLProtocol.session(), defaults: UserDefaults(suiteName: "art-\(UUID().uuidString)")!,
            musicBrainz: URL(string: "https://\(mb)/ws/2/")!, deezer: URL(string: "https://\(dz)/")!, gap: .zero
        )
        let deezer = try #require(ExternalArt.source(.artist(mbid)))
        let chained = ImageSource(url: source.url, headers: source.headers, fallbacks: [deezer])
        let loader = ImageLoader(session: StubURLProtocol.session(), art: art)
        _ = try await loader.image(for: chained, maxPixelSize: 300)
        #expect(StubURLProtocol.requests(for: host).count == 1)
        let image = try #require(StubURLProtocol.requests(for: cdn).first)
        #expect(image.value(forHTTPHeaderField: "X-Api-Key") == nil)
    }

    /// A busy art service must not let a later fallback (the album cover) take the artist's place:
    /// the load fails, and the next one asks again.
    @Test func failedArtLookupStopsTheChain() async {
        let mb = uniqueHost(), cover = uniqueHost()
        StubURLProtocol.register(host: mb) { _ in .response(status: 503, body: Data()) }
        StubURLProtocol.register(host: cover) { _ in
            .response(status: 200, body: Self.posterPNG, headers: ["Content-Type": "image/png"])
        }
        let art = ExternalArtResolver(
            session: StubURLProtocol.session(), defaults: UserDefaults(suiteName: "art-\(UUID().uuidString)")!,
            musicBrainz: URL(string: "https://\(mb)/ws/2/")!, gap: .zero
        )
        let deezer = ExternalArt.source(.artist("f0d1a1a6-0f0b-4a2b-9f5c-1c2d3e4f5a6b"))!
        let chained = ImageSource(url: deezer.url, fallbacks: [ImageSource(url: URL(string: "https://\(cover)/c.jpg")!)])
        let loader = ImageLoader(session: StubURLProtocol.session(), art: art)
        await #expect(throws: ImageLoadError.lookupFailed) { try await loader.image(for: chained, maxPixelSize: 300) }
        #expect(StubURLProtocol.requests(for: cover).isEmpty)
    }

    @Test func deezerLookupWithNoArtFails() async {
        let suite = "art-\(UUID().uuidString)"
        for source in ArtSource.allCases { UserDefaults(suiteName: suite)!.set(false, forKey: source.enabledKey) }
        let art = ExternalArtResolver(session: StubURLProtocol.session(), defaults: UserDefaults(suiteName: suite)!)
        let deezer = ExternalArt.source(.artist("f0d1a1a6-0f0b-4a2b-9f5c-1c2d3e4f5a6b"))!
        let loader = ImageLoader(session: StubURLProtocol.session(), art: art)
        await #expect(throws: ImageLoadError.noArt) { try await loader.image(for: deezer, maxPixelSize: 300) }
    }

    @Test func throwsWhenEveryFallbackFails() async {
        let remoteHost = uniqueHost()
        StubURLProtocol.register(host: host) { _ in .response(status: 404, body: Data()) }
        StubURLProtocol.register(host: remoteHost) { _ in .response(status: 404, body: Data()) }
        let chained = ImageSource(url: source.url, headers: source.headers,
                                  fallbacks: [ImageSource(url: URL(string: "https://\(remoteHost)/p.jpg")!)])
        let loader = ImageLoader(session: StubURLProtocol.session())
        await #expect(throws: (any Error).self) { try await loader.image(for: chained, maxPixelSize: 300) }
    }
}
