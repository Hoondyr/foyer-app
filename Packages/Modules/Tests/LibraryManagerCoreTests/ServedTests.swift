import Core
import Foundation
import Testing
@testable import LibraryManagerCore

private struct Thing: Identifiable, Sendable { let id: Int }

@Suite struct ServedTests {
    @Test func sameItemOnTwoServersHasTwoIDs() {
        let one = Served(server: ServerTag(id: UUID(), name: "A"), item: Thing(id: 7))
        let two = Served(server: ServerTag(id: UUID(), name: "B"), item: Thing(id: 7))
        #expect(one.id != two.id)
        #expect(one.id.item == two.id.item)
    }
}
