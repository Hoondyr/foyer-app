import Core
import Foundation
import LibraryManagerCore
import Observation

/// Add Artist's options: the shared profile and folder choices plus Lidarr's metadata profile.
@MainActor
@Observable
public final class ArtistAddModel {
    public let options: AddMediaOptionsModel
    public private(set) var metadataProfiles: [MetadataProfile] = []
    public private(set) var metadataError: APIError?
    public var selectedMetadataProfileID: Int?

    @ObservationIgnored private let loadMetadataProfiles: @Sendable () async throws(APIError) -> [MetadataProfile]
    @ObservationIgnored private let defaults: UserDefaults
    static let metadataKey = "add.lidarr.metadataProfileID"

    public init(client: any LidarrServicing, defaults: UserDefaults = .standard) {
        options = AddMediaOptionsModel(
            loadProfiles: { () async throws(APIError) in try await client.qualityProfiles() },
            loadFolders: { () async throws(APIError) in try await client.rootFolders() },
            defaults: defaults,
            kindID: "lidarr"
        )
        loadMetadataProfiles = { () async throws(APIError) in try await client.metadataProfiles() }
        self.defaults = defaults
    }

    public var error: APIError? { options.error ?? metadataError }

    public var canSubmit: Bool {
        guard options.canSubmit, let selectedMetadataProfileID else { return false }
        return metadataProfiles.contains { $0.id == selectedMetadataProfileID }
    }

    public func load() async {
        await options.load()
        await loadMetadata()
    }

    private func loadMetadata() async {
        do throws(APIError) {
            metadataProfiles = try await loadMetadataProfiles()
            metadataError = nil
        } catch {
            metadataError = error
            return
        }
        let remembered = defaults.object(forKey: Self.metadataKey) as? Int
        selectedMetadataProfileID = metadataProfiles.first { $0.id == remembered }?.id ?? metadataProfiles.first?.id
    }

    public func rememberSelection() {
        options.rememberSelection()
        if let selectedMetadataProfileID { defaults.set(selectedMetadataProfileID, forKey: Self.metadataKey) }
    }

    /// What to send, or nil until every list has a choice. The Monitored switch off means "None".
    public func addOptions(monitor: AlbumMonitorOption, monitorNewItems: NewAlbumMonitoring, tags: [Int] = []) -> ArtistAddOptions? {
        guard canSubmit, let profile = options.selectedProfileID, let folder = options.selectedFolderPath,
              let metadata = selectedMetadataProfileID else { return nil }
        return ArtistAddOptions(
            qualityProfileID: profile, metadataProfileID: metadata, rootFolderPath: folder,
            monitor: options.monitored ? monitor : .none, monitorNewItems: monitorNewItems, tags: tags, searchNow: options.searchNow
        )
    }
}
