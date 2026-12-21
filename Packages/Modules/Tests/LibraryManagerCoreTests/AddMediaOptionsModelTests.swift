import Core
import Foundation
import Testing
@testable import LibraryManagerCore

@MainActor
@Suite struct AddMediaOptionsModelTests {
    let defaults = UserDefaults(suiteName: "test.\(UUID().uuidString)")!
    let profiles = [QualityProfile(id: 4, name: "HD"), QualityProfile(id: 6, name: "UHD")]
    let folders = [RootFolder(id: 1, path: "/tv/", freeSpace: 100, accessible: true), RootFolder(id: 2, path: "/tv2/", freeSpace: 50, accessible: true)]

    func makeModel(profilesError: APIError? = nil, foldersError: APIError? = nil) -> AddMediaOptionsModel {
        let profiles = profiles, folders = folders
        return AddMediaOptionsModel(
            loadProfiles: { () throws(APIError) in if let profilesError { throw profilesError }; return profiles },
            loadFolders: { () throws(APIError) in if let foldersError { throw foldersError }; return folders },
            defaults: defaults,
            kindID: "sonarr"
        )
    }

    @Test func preselectsRememberedProfileAndFolder() async {
        defaults.set(6, forKey: "add.sonarr.profileID")
        defaults.set("/tv2/", forKey: "add.sonarr.folder")
        let model = makeModel()
        await model.load()
        #expect(model.selectedProfileID == 6)
        #expect(model.selectedFolderPath == "/tv2/")
        #expect(model.canSubmit)
    }

    @Test func fallsBackToFirstWhenRememberedMissing() async {
        defaults.set(99, forKey: "add.sonarr.profileID")
        defaults.set("/gone/", forKey: "add.sonarr.folder")
        let model = makeModel()
        await model.load()
        #expect(model.selectedProfileID == 4)
        #expect(model.selectedFolderPath == "/tv/")
    }

    @Test func cannotSubmitWithoutProfileOrFolder() async {
        let model = makeModel()
        #expect(!model.canSubmit)
        await model.load()
        model.selectedFolderPath = nil
        #expect(!model.canSubmit)
    }

    @Test func rememberSelectionWritesDefaults() async {
        let model = makeModel()
        await model.load()
        model.selectedProfileID = 6
        model.selectedFolderPath = "/tv2/"
        model.rememberSelection()
        #expect(defaults.integer(forKey: "add.sonarr.profileID") == 6)
        #expect(defaults.string(forKey: "add.sonarr.folder") == "/tv2/")
    }

    @Test func loadFailureSurfacesError() async {
        let model = makeModel(foldersError: .unreachable("down"))
        await model.load()
        #expect(model.error == .unreachable("down"))
        #expect(!model.canSubmit)
    }

    @Test func defaultsToMonitoredWithoutSearching() {
        let model = makeModel()
        #expect(model.monitored)
        #expect(!model.searchNow)
    }
}
