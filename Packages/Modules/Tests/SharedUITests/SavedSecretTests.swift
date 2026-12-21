import Testing
@testable import SharedUI

@Suite struct SavedSecretTests {
    @Test func sameKindOfSignInKeepsTheSavedSecret() {
        #expect(SavedSecret.canKeep(savedIsLogin: true, usesPassword: true))
        #expect(SavedSecret.canKeep(savedIsLogin: false, usesPassword: false))
    }

    @Test func switchingBetweenKeyAndPasswordNeedsANewSecret() {
        #expect(!SavedSecret.canKeep(savedIsLogin: false, usesPassword: true))
        #expect(!SavedSecret.canKeep(savedIsLogin: true, usesPassword: false))
    }

    @Test func kindsWithOnlyAnAPIKeyKeepIt() {
        #expect(SavedSecret.canKeep(savedIsLogin: nil, usesPassword: true))
    }
}
