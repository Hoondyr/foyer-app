import Foundation
import SwiftUI
import Testing
@testable import SharedUI

@MainActor
@Suite struct PosterAndSwitchTests {
    // A grid poster loads again, sharper, when its card grows.
    @Test func posterPixelsFollowWidth() {
        #expect(PosterSizing.pixels(width: 100, aspectRatio: 2.0 / 3.0, scale: 3) == 675)
    }

    @Test func posterReloadsOnlyWhenItNeedsMorePixels() {
        #expect(PosterSizing.needsSharper(loaded: nil, wanted: 300))
        #expect(PosterSizing.needsSharper(loaded: 300, wanted: 450))
        #expect(!PosterSizing.needsSharper(loaded: 450, wanted: 300))
        #expect(!PosterSizing.needsSharper(loaded: 450, wanted: 450))
    }

    // The switch only counts as changed when what it shows changes, so a
    // redraw at the top of the app doesn't redraw both Library lists.
    @Test func librarySwitchEqualityIgnoresItsAction() {
        let options = [LibrarySwitch.Option(id: "sonarr", title: "Series"), LibrarySwitch.Option(id: "radarr", title: "Movies")]
        let one = LibrarySwitch(options: options, current: "sonarr") { _ in }
        let two = LibrarySwitch(options: options, current: "sonarr") { _ in }
        let moved = LibrarySwitch(options: options, current: "radarr") { _ in }
        #expect(one == two)
        #expect(one != moved)
    }
}
