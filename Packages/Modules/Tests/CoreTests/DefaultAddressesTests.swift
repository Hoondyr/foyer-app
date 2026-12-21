import Foundation
import Testing
@testable import Core

@Suite struct DefaultAddressesTests {
    @Test func prefillAddsDefaultPort() {
        #expect(DefaultAddresses.prefill("http://192.168.1.5", port: 8989) == "http://192.168.1.5:8989")
        #expect(DefaultAddresses.prefill("  192.168.1.5/ ", port: 7878) == "192.168.1.5:7878")
    }

    @Test func prefillKeepsExplicitPort() {
        #expect(DefaultAddresses.prefill("http://nas:9000/", port: 8989) == "http://nas:9000")
    }

    @Test func prefillLeavesPathsAlone() {
        #expect(DefaultAddresses.prefill("https://example.com/sonarr", port: 8989) == "https://example.com/sonarr")
    }

    @Test func prefillWithoutPort() {
        #expect(DefaultAddresses.prefill("https://example.com", port: nil) == "https://example.com")
    }

    @Test func prefillEmpty() {
        #expect(DefaultAddresses.prefill("   ", port: 8989) == "")
    }

    @Test func defaultsRoundTrip() {
        let defaults = UserDefaults(suiteName: "test.\(UUID().uuidString)")!
        #expect(DefaultAddresses.load(from: defaults) == DefaultAddresses(main: "", fallback: ""))
        DefaultAddresses(main: "http://192.168.1.5", fallback: "https://example.com").save(to: defaults)
        #expect(DefaultAddresses.load(from: defaults) == DefaultAddresses(main: "http://192.168.1.5", fallback: "https://example.com"))
    }
}
