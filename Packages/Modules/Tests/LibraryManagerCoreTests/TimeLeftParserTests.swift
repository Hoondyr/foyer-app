import Foundation
import Testing
@testable import LibraryManagerCore

@Suite struct TimeLeftParserTests {
    @Test func parsesHoursMinutesSeconds() {
        #expect(TimeLeftParser.parse("00:12:34") == .seconds(754))
    }

    @Test func parsesDays() {
        #expect(TimeLeftParser.parse("1.02:03:04") == .seconds(93_784))
    }

    @Test func parsesFractionalSeconds() {
        #expect(TimeLeftParser.parse("00:00:05.5000000") == .seconds(5))
    }

    @Test func rejectsMissingOrGarbage() {
        #expect(TimeLeftParser.parse(nil) == nil)
        #expect(TimeLeftParser.parse("garbage") == nil)
        #expect(TimeLeftParser.parse("") == nil)
    }

    @Test func progressHandlesZeroSize() {
        #expect(downloadProgress(size: 0, sizeLeft: 0) == 0)
        #expect(downloadProgress(size: 100, sizeLeft: 25) == 0.75)
        #expect(downloadProgress(size: 100, sizeLeft: 150) == 0)
    }
}
