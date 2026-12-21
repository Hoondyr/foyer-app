import Testing
@testable import SharedUI

// Results go into lets first: #expect can't call mutating methods on a var.
@Suite struct LoadGateTests {
    @Test func loadsTheFirstTime() {
        var gate = LoadGate<String>()
        let load = gate.start("A")
        #expect(load)
    }

    @Test func comingBackAfterALoadDoesNotReload() {
        var gate = LoadGate<String>()
        _ = gate.start("A")
        let shown = gate.finish("A", current: "A")
        let again = gate.start("A")
        #expect(shown)
        #expect(!again)
    }

    @Test func newKeyReloads() {
        var gate = LoadGate<String>()
        _ = gate.start("A")
        _ = gate.finish("A", current: "A")
        let load = gate.start("B")
        #expect(load)
    }

    /// Switching A → B → A quickly: B's load was cut off, so A must load again.
    @Test func switchingBackBeforeTheOtherLoadFinishedReloads() {
        var gate = LoadGate<String>()
        _ = gate.start("A")
        _ = gate.finish("A", current: "A")
        _ = gate.start("B")
        let load = gate.start("A")
        #expect(load)
    }

    /// A slow load for the server you left must not replace the one you're on.
    @Test func staleResultIsDropped() {
        var gate = LoadGate<String>()
        _ = gate.start("B")
        _ = gate.start("A")
        let stale = gate.finish("B", current: "A")
        let fresh = gate.finish("A", current: "A")
        let again = gate.start("A")
        #expect(!stale)
        #expect(fresh)
        #expect(!again)
    }

    @Test func failedLoadIsRetried() {
        var gate = LoadGate<String>()
        _ = gate.start("A")
        let retry = gate.start("A")
        #expect(retry)
    }
}
