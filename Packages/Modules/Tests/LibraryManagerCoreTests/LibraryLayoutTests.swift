import Testing
@testable import LibraryManagerCore

@Suite struct LibraryLayoutTests {
    @Test func layoutStoresAsPlainNames() {
        #expect(LibraryLayout(rawValue: "grid") == .grid)
        #expect(LibraryLayout.list.rawValue == "list")
        #expect(LibraryLayout.list.title == "List")
        #expect(LibraryLayout.grid.title == "Grid")
    }
}
