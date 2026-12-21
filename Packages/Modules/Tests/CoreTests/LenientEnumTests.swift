import Foundation
import Testing
@testable import Core

private enum Status: String, LenientEnum {
    case continuing, ended, unknown
}

private struct Box: Decodable { let s: Status }

@Suite struct LenientEnumTests {
    @Test func decodesKnownCase() throws {
        #expect(try JSONDecoder().decode(Box.self, from: Data(#"{"s":"continuing"}"#.utf8)).s == .continuing)
    }

    @Test func unknownStringFallsBackToUnknown() throws {
        #expect(try JSONDecoder().decode(Box.self, from: Data(#"{"s":"somethingNew"}"#.utf8)).s == .unknown)
    }
}
