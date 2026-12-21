import Core
import Foundation
import Observation

/// The options shared by "add series" and "add movie": quality profile, root folder,
/// monitoring and search-on-add. Remembers the last choice per service.
@MainActor
@Observable
public final class AddMediaOptionsModel {
    public private(set) var profiles: [QualityProfile] = []
    public private(set) var folders: [RootFolder] = []
    public private(set) var isLoading = false
    public private(set) var error: APIError?
    public var selectedProfileID: Int?
    public var selectedFolderPath: String?
    public var monitored = true
    public var searchNow = false

    @ObservationIgnored private let loadProfiles: @Sendable () async throws(APIError) -> [QualityProfile]
    @ObservationIgnored private let loadFolders: @Sendable () async throws(APIError) -> [RootFolder]
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let profileKey: String
    @ObservationIgnored private let folderKey: String

    public init(
        loadProfiles: @escaping @Sendable () async throws(APIError) -> [QualityProfile],
        loadFolders: @escaping @Sendable () async throws(APIError) -> [RootFolder],
        defaults: UserDefaults = .standard,
        kindID: String
    ) {
        self.loadProfiles = loadProfiles
        self.loadFolders = loadFolders
        self.defaults = defaults
        profileKey = "add.\(kindID).profileID"
        folderKey = "add.\(kindID).folder"
    }

    public var canSubmit: Bool {
        guard let selectedProfileID, let selectedFolderPath else { return false }
        return profiles.contains { $0.id == selectedProfileID } && folders.contains { $0.path == selectedFolderPath }
    }

    public func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            async let profilesTask = loadProfiles()
            async let foldersTask = loadFolders()
            (profiles, folders) = try await (profilesTask, foldersTask)
            error = nil
        } catch let failure as APIError {
            error = failure
            return
        } catch {
            self.error = .unreachable(error.localizedDescription)
            return
        }
        let rememberedProfile = defaults.object(forKey: profileKey) as? Int
        selectedProfileID = profiles.first { $0.id == rememberedProfile }?.id ?? profiles.first?.id
        let rememberedFolder = defaults.string(forKey: folderKey)
        selectedFolderPath = folders.first { $0.path == rememberedFolder }?.path ?? folders.first?.path
    }

    public func rememberSelection() {
        if let selectedProfileID { defaults.set(selectedProfileID, forKey: profileKey) }
        if let selectedFolderPath { defaults.set(selectedFolderPath, forKey: folderKey) }
    }
}
