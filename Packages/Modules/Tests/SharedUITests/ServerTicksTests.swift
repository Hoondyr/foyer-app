import Foundation
import Testing
@testable import SharedUI

@Suite struct ServerTicksTests {
    let a = UUID()
    let b = UUID()
    let c = UUID()

    @Test func keepsSavedTicksInServerOrder() {
        let saved = ServerTicks.encode([c, a])
        #expect(ServerTicks.resolve(saved: saved, legacy: "", available: [a, b, c]) == [a, c])
    }

    @Test func dropsGoneServers() {
        let saved = ServerTicks.encode([UUID(), b])
        #expect(ServerTicks.resolve(saved: saved, legacy: "", available: [a, b]) == [b])
    }

    @Test func upgradesFromSingleSelection() {
        #expect(ServerTicks.resolve(saved: "", legacy: b.uuidString, available: [a, b]) == [b])
    }

    @Test func fallsBackToFirst() {
        #expect(ServerTicks.resolve(saved: UUID().uuidString, legacy: UUID().uuidString, available: [a, b]) == [a])
        #expect(ServerTicks.resolve(saved: "", legacy: "", available: []) == [])
    }

    @Test func togglesInServerOrder() {
        #expect(ServerTicks.toggle(c, in: [a], available: [a, b, c]) == [a, c])
        #expect(ServerTicks.toggle(a, in: [a, c], available: [a, b, c]) == [c])
    }

    @Test func cannotUntickTheLast() {
        #expect(ServerTicks.toggle(a, in: [a], available: [a, b]) == [a])
    }

    @Test func encodeRoundTrips() {
        #expect(ServerTicks.resolve(saved: ServerTicks.encode([a, b]), legacy: "", available: [a, b]) == [a, b])
    }
}
