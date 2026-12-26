import Foundation
import Testing
@testable import Core

@Suite struct ServerURLTests {
    @Test func addsHTTPSchemeToBareIPAndPort() throws {
        #expect(try ServerURL.normalize("192.168.1.5:8989").absoluteString == "http://192.168.1.5:8989/")
    }

    @Test func trimsWhitespaceAndAddsTrailingSlash() throws {
        #expect(try ServerURL.normalize("  https://host/sonarr  ").absoluteString == "https://host/sonarr/")
    }

    @Test func keepsExistingTrailingSlash() throws {
        #expect(try ServerURL.normalize("https://host/sonarr/").absoluteString == "https://host/sonarr/")
    }

    @Test func addsSchemeToBareHostname() throws {
        #expect(try ServerURL.normalize("nas.local").absoluteString == "http://nas.local/")
    }

    @Test func rejectsEmptyInput() {
        #expect(throws: APIError.self) { try ServerURL.normalize("") }
        #expect(throws: APIError.self) { try ServerURL.normalize("   ") }
    }

    @Test func rejectsURLWithoutHost() {
        #expect(throws: APIError.self) { try ServerURL.normalize("http://") }
    }

    @Test(arguments: [
        "http://sonarr.example.com/", "http://203.0.113.9:8989/", "http://172.32.0.1/", "http://100.128.0.1/", "http://[2001:db8::1]:8989/",
    ])
    func publicHTTPIsExposed(_ address: String) throws {
        #expect(ServerURL.isExposed(try #require(URL(string: address))))
    }

    @Test(arguments: [
        "https://sonarr.example.com/", "http://192.168.1.5:8989/", "http://10.0.0.2/", "http://172.16.0.1/", "http://172.31.255.1/",
        "http://127.0.0.1/", "http://169.254.1.1/", "http://100.64.0.1/", "http://100.127.1.1/", "http://nas/", "http://localhost:8989/",
        "http://NAS.local/", "http://nas.lan/", "http://nas.home.arpa/", "http://nas.internal/", "http://nas.tail1234.ts.net/",
        "http://[::1]/", "http://[fe80::1]/", "http://[fd12:3456::1]:8989/", "ssh://root@example.com/",
    ])
    func httpsHomeAndVPNAddressesAreNot(_ address: String) throws {
        #expect(!ServerURL.isExposed(try #require(URL(string: address))))
    }
}
