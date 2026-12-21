import Foundation
import Testing
@testable import Core

@Suite struct WebLinkTests {
    let profiles = WebLink(title: "Profiles", path: "settings/profiles", systemImage: "slider.horizontal.3")

    @Test func linksKeepBasePath() {
        #expect(profiles.url(base: URL(string: "https://h/sonarr/")!).absoluteString == "https://h/sonarr/settings/profiles")
        #expect(profiles.url(base: URL(string: "https://h/sonarr")!).absoluteString == "https://h/sonarr/settings/profiles")
    }

    @Test func rootBaseURL() {
        let system = WebLink(title: "System", path: "system/status", systemImage: "gear")
        #expect(system.url(base: URL(string: "http://10.0.0.2:8989")!).absoluteString == "http://10.0.0.2:8989/system/status")
        #expect(system.url(base: URL(string: "http://10.0.0.2:8989/")!).absoluteString == "http://10.0.0.2:8989/system/status")
    }

    @Test func mediaLinkUsesSlug() {
        #expect(WebLink.media("series", slug: "the-expanse").path == "series/the-expanse")
    }

    @Test func kindDefaultsToNoLinks() {
        #expect(ServiceKind(id: "x", displayName: "X", systemImage: "x", defaultPort: nil).webLinks.isEmpty)
    }

    @Test func fragmentPathsBecomeFragments() throws {
        let base = try #require(URL(string: "https://nas.local:9443/"))
        let link = WebLink(title: "Containers", path: "#!/2/docker/containers", systemImage: "shippingbox")
        #expect(link.url(base: base).absoluteString == "https://nas.local:9443/#!/2/docker/containers")
        let proxied = try #require(URL(string: "https://example.com/portainer"))
        #expect(link.url(base: proxied).absoluteString == "https://example.com/portainer/#!/2/docker/containers")
    }
}
