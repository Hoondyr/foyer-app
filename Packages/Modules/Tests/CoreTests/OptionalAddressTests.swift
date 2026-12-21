import Foundation
import Testing
@testable import Core

@Suite struct OptionalAddressTests {
    @Test func fallbackValidation() {
        #expect(ServerURL.optional("") == .none)
        #expect(ServerURL.optional("   ") == .none)
        #expect(ServerURL.optional("vpn.example.com") == .valid(URL(string: "http://vpn.example.com/")!))
        #expect(ServerURL.optional("https://sonarr.example.com") == .valid(URL(string: "https://sonarr.example.com/")!))
        #expect(ServerURL.optional("http://") == .invalid)
    }
}
