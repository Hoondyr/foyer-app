import Core
import LibraryManagerCore
import LibraryManagerUI
import LidarrCore
import SharedUI
import SwiftUI

/// Edit Artist: monitoring, new albums, quality and metadata profiles, path and tags.
struct ArtistEditForm: View {
    let artist: Artist
    let client: any LidarrServicing
    let save: (ArtistEditDraft, Bool) async -> Bool

    @State private var draft: ArtistEditDraft
    @State private var lists: MediaEditLists
    @State private var metadataProfiles: [MetadataProfile] = []
    @Environment(FeedbackCenter.self) private var feedback

    init(artist: Artist, client: any LidarrServicing, save: @escaping (ArtistEditDraft, Bool) async -> Bool) {
        self.artist = artist
        self.client = client
        self.save = save
        _draft = State(initialValue: ArtistEditDraft(artist: artist))
        let client = client
        _lists = State(initialValue: MediaEditLists(
            profiles: { () async throws(APIError) in try await client.qualityProfiles() },
            roots: { () async throws(APIError) in try await client.rootFolders() },
            tags: { () async throws(APIError) in try await client.tags() }
        ))
    }

    var body: some View {
        MediaEditSheet(title: "Edit Artist", hasChanges: !draft.isEmpty && hasFolder, pathChanged: draft.pathChanged, save: { await save(draft, $0) }) {
            Section {
                Toggle("Monitored", isOn: $draft.monitored)
                Picker("New Albums", selection: $draft.monitorNewItems) {
                    ForEach(NewAlbumMonitoring.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            }
            Section {
                Picker("Quality Profile", selection: $draft.qualityProfileID) {
                    ForEach(profileOptions) { Text($0.name).tag($0.id) }
                }
                Picker("Metadata Profile", selection: $draft.metadataProfileID) {
                    ForEach(metadataOptions) { Text($0.name).tag($0.id) }
                }
            }
            Section("Path") {
                MediaPathRows(path: $draft.path, roots: lists.roots)
            }
            Section {
                NavigationLink {
                    TagPicker(source: client, selection: $draft.tagIDs, tags: $lists.tags)
                } label: {
                    LabeledContent("Tags", value: tagSummary(draft.tagIDs, in: lists.tags))
                }
            }
        }
        .task { await loadLists() }
    }

    /// A cleared folder name would point the path at its root folder, so Save waits for one.
    private var hasFolder: Bool { FolderPath.split(draft.path, roots: lists.roots.map(\.path)).isComplete }

    /// The loaded profiles, or the current one until they arrive, so the picker always has its value.
    private var profileOptions: [QualityProfile] {
        lists.profiles.isEmpty ? [QualityProfile(id: draft.qualityProfileID, name: "Current")] : lists.profiles
    }

    private var metadataOptions: [MetadataProfile] {
        metadataProfiles.isEmpty ? [MetadataProfile(id: draft.metadataProfileID, name: "Current")] : metadataProfiles
    }

    private func loadLists() async {
        await lists.load()
        if let error = lists.error { feedback.fail(error) }
        do throws(APIError) {
            metadataProfiles = try await client.metadataProfiles()
        } catch {
            if error != .cancelled { feedback.fail(error) }
        }
    }
}
