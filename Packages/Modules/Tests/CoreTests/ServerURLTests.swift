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
}
