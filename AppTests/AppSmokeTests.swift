import XCTest

final class AppSmokeTests: XCTestCase {
    func testAppBundleHasDisplayName() {
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String, "Foyer")
    }
}
