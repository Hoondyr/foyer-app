import Foundation
import Testing
@testable import Core

@Suite struct CertificateTrustTests {
    @Test func formatsFingerprint() {
        #expect(CertificateFingerprint.format([0xAB, 0x01, 0xFF]) == "AB:01:FF")
    }

    @Test func realCertificateUsesTheSystemCheck() {
        #expect(TrustDecision.decide(systemTrusts: true, fingerprint: "A", pinned: nil) == .useDefault)
    }

    @Test func pinnedCertificateIsTrusted() {
        #expect(TrustDecision.decide(systemTrusts: false, fingerprint: "AA:BB", pinned: "AA:BB") == .trust)
    }

    @Test func changedOrUnpinnedCertificateIsNotTrusted() {
        #expect(TrustDecision.decide(systemTrusts: false, fingerprint: "CC:DD", pinned: "AA:BB") == .useDefault)
        #expect(TrustDecision.decide(systemTrusts: false, fingerprint: "AA:BB", pinned: nil) == .useDefault)
        #expect(TrustDecision.decide(systemTrusts: false, fingerprint: nil, pinned: "AA:BB") == .useDefault)
    }

    @Test func hostKeysIncludeThePort() throws {
        #expect(CertificatePins.hostKey(for: try #require(URL(string: "https://NAS.local:9443/api"))) == "nas.local:9443")
        #expect(CertificatePins.hostKey(for: try #require(URL(string: "https://nas.local/portainer"))) == "nas.local:443")
    }

    @Test func pinsArePerHostAndSurviveBeingSaved() throws {
        var pins = CertificatePins()
        pins.trust("AA", for: "nas:9443")
        #expect(pins.pin(for: "nas:9443") == "AA")
        #expect(pins.pin(for: "nas:443") == nil)
        let restored = try #require(CertificatePins(rawValue: pins.rawValue))
        #expect(restored.pin(for: "nas:9443") == "AA")
        pins.forget("nas:9443")
        #expect(pins.pin(for: "nas:9443") == nil)
    }

    @Test func storeKeepsPinsInDefaults() throws {
        let defaults = try #require(UserDefaults(suiteName: "pins-\(UUID())"))
        CertificateTrustStore(defaults: defaults).trust("AA", for: "nas:9443")
        #expect(CertificateTrustStore(defaults: defaults).pin(for: "nas:9443") == "AA")
    }

    @Test func untrustedCertificateErrorNamesTheHost() throws {
        let url = try #require(URL(string: "https://nas.local:9443/api/system/status"))
        let error = URLError(.serverCertificateUntrusted, userInfo: [NSURLErrorFailingURLErrorKey: url])
        #expect(HTTPClient.map(error) == .untrustedCertificate(host: "nas.local:9443"))
    }
}
