import Foundation
import Testing
@testable import Core

private struct Box: Decodable { let d: Date }

@Suite struct ServerDateTests {
    func decode(_ string: String) throws -> Date {
        try JSONDecoder.server.decode(Box.self, from: Data(#"{"d":"\#(string)"}"#.utf8)).d
    }

    let expected = Date(timeIntervalSince1970: 1_709_668_800) // 2024-03-05T20:00:00Z

    @Test func decodesWholeSeconds() throws {
        #expect(try decode("2024-03-05T20:00:00Z") == expected)
    }

    @Test func decodesMilliseconds() throws {
        #expect(abs(try decode("2024-03-05T20:00:00.123Z").timeIntervalSince(expected) - 0.123) < 0.001)
    }

    @Test func decodesSevenDigitFraction() throws {
        #expect(abs(try decode("2024-03-05T20:00:00.1234567Z").timeIntervalSince(expected) - 0.123) < 0.001)
    }

    @Test func decodesDateOnlyAsUTCMidnight() throws {
        #expect(try decode("2024-03-05") == Date(timeIntervalSince1970: 1_709_596_800))
    }

    @Test func rejectsGarbage() {
        #expect(throws: (any Error).self) { try decode("not a date") }
    }

    @Test func encoderWritesISO8601() throws {
        let data = try JSONEncoder.server.encode(["d": expected])
        #expect(String(decoding: data, as: UTF8.self) == #"{"d":"2024-03-05T20:00:00Z"}"#)
    }
}
