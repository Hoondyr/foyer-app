import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
import TestSupport
@testable import Core

@Suite struct SiteIconsTests {
    let page = URL(string: "https://a.org/x/")!

    @Test func prefersLargestTouchIcon() {
        let html = """
        <head><link rel="icon" href="/fav.png" sizes="32x32">
        <link rel="apple-touch-icon" sizes="120x120" href="/t120.png">
        <link rel="apple-touch-icon" sizes="180x180" href="/t180.png"></head>
        """
        #expect(SiteIcons.candidates(html: html, page: page).map(\.absoluteString) == [
            "https://a.org/t180.png", "https://a.org/t120.png", "https://a.org/fav.png",
            "https://a.org/apple-touch-icon.png", "https://a.org/favicon.ico",
        ])
    }

    @Test func resolvesRelativeAndProtocolRelative() {
        let html = #"<link rel="icon" href="i.png" sizes="64x64"><link rel="icon" href="//cdn.x.org/i.png" sizes="32x32">"#
        let urls = SiteIcons.candidates(html: html, page: page).map(\.absoluteString)
        #expect(urls.prefix(2) == ["https://a.org/x/i.png", "https://cdn.x.org/i.png"])
    }

    @Test func attributesAnyOrderAndQuotes() {
        let html = "<LINK href=/f.png?a=1&amp;b=2 REL='shortcut icon' sizes=32x32>"
        #expect(SiteIcons.candidates(html: html, page: page).first?.absoluteString == "https://a.org/f.png?a=1&b=2")
    }

    @Test func skipsSVG() {
        let html = #"<link rel="icon" href="/a.svg"><link rel="icon" type="image/svg+xml" href="/b"><link rel="stylesheet" href="/s.css">"#
        #expect(SiteIcons.candidates(html: html, page: page).map(\.absoluteString) == [
            "https://a.org/apple-touch-icon.png", "https://a.org/favicon.ico",
        ])
    }

    @Test func noLinksGivesOriginFallbacks() {
        #expect(SiteIcons.candidates(html: "", page: URL(string: "http://10.0.0.2:9696/login")!).map(\.absoluteString) == [
            "http://10.0.0.2:9696/apple-touch-icon.png", "http://10.0.0.2:9696/favicon.ico",
        ])
    }

    @Test func titleDecodesEntities() {
        #expect(SiteIcons.title(html: "<html><TITLE> A &amp; B </TITLE>") == "A & B")
        #expect(SiteIcons.title(html: "<title>  </title>") == nil)
        #expect(SiteIcons.title(html: "no title") == nil)
    }

    @Test func fetchPicksFirstImage() async {
        let host = uniqueHost()
        let png = Data([0x89, 0x50, 0x4E, 0x47])
        StubURLProtocol.register(host: host) { request in
            switch request.url?.path {
            case "/": .response(status: 200, body: Data(#"<title>Seedpool</title><link rel="apple-touch-icon" href="/t.png"><link rel="icon" href="/i.png">"#.utf8), headers: ["Content-Type": "text/html"])
            case "/t.png": .response(status: 404, body: Data())
            case "/i.png": .response(status: 200, body: png, headers: ["Content-Type": "image/png"])
            default: .response(status: 404, body: Data())
            }
        }
        let result = await SiteIconFetcher(session: StubURLProtocol.session()).fetch(URL(string: "https://\(host)/")!)
        #expect(result == SiteIconResult(image: png, title: "Seedpool"))
    }

    @Test func fetchIgnoresHTMLMasqueradingAsImage() async {
        let host = uniqueHost()
        StubURLProtocol.register(host: host) { _ in
            .response(status: 200, body: Data("<html>Just a moment</html>".utf8), headers: ["Content-Type": "text/html"])
        }
        let result = await SiteIconFetcher(session: StubURLProtocol.session()).fetch(URL(string: "https://\(host)/")!)
        #expect(result.image == nil)
    }

    @Test func fetchSurvivesPageFailure() async {
        let host = uniqueHost()
        let ico = Data([0, 0, 1, 0])
        StubURLProtocol.register(host: host) { request in
            request.url?.path == "/favicon.ico"
                ? .response(status: 200, body: ico, headers: ["Content-Type": "image/x-icon"])
                : .response(status: 403, body: Data())
        }
        let result = await SiteIconFetcher(session: StubURLProtocol.session()).fetch(URL(string: "https://\(host)/")!)
        #expect(result == SiteIconResult(image: ico, title: nil))
    }

    @Test func fetchSkipsSVGServedAsImage() async {
        let host = uniqueHost()
        let ico = Data([0, 0, 1, 0])
        StubURLProtocol.register(host: host) { request in
            switch request.url?.path {
            case "/apple-touch-icon.png": .response(status: 200, body: Data("<svg/>".utf8), headers: ["Content-Type": "image/svg+xml"])
            case "/favicon.ico": .response(status: 200, body: ico, headers: ["Content-Type": "image/x-icon"])
            default: .response(status: 404, body: Data())
            }
        }
        let result = await SiteIconFetcher(session: StubURLProtocol.session()).fetch(URL(string: "https://\(host)/")!)
        #expect(result.image == ico)
    }
}
