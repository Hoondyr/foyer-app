import Testing
@testable import LibraryManagerCore

@Suite struct QualityProfileNameTests {
    let profiles = [QualityProfile(id: 1, name: "Any"), QualityProfile(id: 4, name: "HD-1080p")]

    @Test func findsTheProfileName() {
        #expect(QualityProfile.name(of: 4, in: profiles) == "HD-1080p")
    }

    @Test func unknownIdShowsNothing() {
        #expect(QualityProfile.name(of: 9, in: profiles) == nil)
        #expect(QualityProfile.name(of: 4, in: []) == nil)
    }
}
