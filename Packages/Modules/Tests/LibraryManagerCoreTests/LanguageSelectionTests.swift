import Testing
@testable import LibraryManagerCore

@Suite struct LanguageSelectionTests {
    // Unknown is language id 0 on Sonarr and Radarr.
    @Test func pickingALanguageDropsUnknown() {
        #expect(LanguageOption.toggling(1, in: [0]) == [1])
        #expect(LanguageOption.toggling(2, in: [0, 1]) == [1, 2])
    }

    @Test func pickingUnknownDropsTheOthers() {
        #expect(LanguageOption.toggling(0, in: [1, 2]) == [0])
    }

    @Test func untickingRemovesOnlyThatLanguage() {
        #expect(LanguageOption.toggling(1, in: [1, 2]) == [2])
        #expect(LanguageOption.toggling(0, in: [0]) == [])
    }
}
