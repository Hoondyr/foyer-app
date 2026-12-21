import XCTest
import SharedUI

final class KeychainStoreTests: XCTestCase {
    func testRoundTripUpdateAndRemove() throws {
        let store = KeychainStore(service: "io.github.hoondyr.foyer.tests.\(UUID().uuidString)")
        let account = UUID().uuidString

        try store.setSecret("a", for: account)
        XCTAssertEqual(try store.secret(for: account), "a")

        try store.setSecret("b", for: account)
        XCTAssertEqual(try store.secret(for: account), "b")

        try store.removeSecret(for: account)
        XCTAssertNil(try store.secret(for: account))
    }

    func testMissingAccountReturnsNil() throws {
        XCTAssertNil(try KeychainStore(service: "io.github.hoondyr.foyer.tests").secret(for: UUID().uuidString))
    }
}
