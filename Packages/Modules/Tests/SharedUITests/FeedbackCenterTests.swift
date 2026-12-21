import Core
import Foundation
import Testing
@testable import SharedUI

@MainActor
@Suite struct FeedbackCenterTests {
    @Test func runShowsWorkingThenSuccess() async {
        let center = FeedbackCenter(dismissDelay: nil)
        let ok = await center.run("Grabbing…", success: "Sent to download client") { () async throws(APIError) in
            #expect(center.banner?.text == "Grabbing…")
            #expect(center.banner?.style == .working)
            #expect(center.haptic == .tap)
        }
        #expect(ok)
        #expect(center.banner?.text == "Sent to download client")
        #expect(center.banner?.style == .success)
        #expect(center.haptic == .success)
    }

    @Test func runShowsFailureWithServerMessage() async {
        let center = FeedbackCenter(dismissDelay: nil)
        let ok = await center.run("Grabbing…", success: "Sent") { () async throws(APIError) in
            throw .server(status: 409, message: "Getting release from indexer failed")
        }
        #expect(!ok)
        #expect(center.banner?.text == "Getting release from indexer failed")
        #expect(center.banner?.style == .failure)
        #expect(center.haptic == .failure)
    }

    @Test func eachHapticBumpsTheTrigger() {
        let center = FeedbackCenter(dismissDelay: nil)
        let start = center.hapticCount
        center.tap()
        center.tap()
        center.selection()
        #expect(center.hapticCount == start + 3)
        #expect(center.haptic == .selection)
    }

    @Test func finishedBannerDismissesAfterDelay() async {
        let center = FeedbackCenter(dismissDelay: .milliseconds(1))
        center.succeed("Done")
        for _ in 0..<200 where center.banner != nil { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(center.banner == nil)
    }

    @Test func workingBannerStaysUp() async {
        let center = FeedbackCenter(dismissDelay: .milliseconds(1))
        center.begin("Searching…")
        try? await Task.sleep(for: .milliseconds(50))
        #expect(center.banner?.text == "Searching…")
    }
}
