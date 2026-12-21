import Core
import LibraryManagerCore
import LibraryManagerUI
import SharedUI
import RadarrCore
import SwiftUI

/// Edit Movie: monitoring, minimum availability, quality profile, path and tags.
struct MovieEditForm: View {
    let movie: Movie
    let client: any RadarrServicing
    let save: (MovieEditDraft, Bool) async -> Bool

    @State private var draft: MovieEditDraft
    @State private var lists: MediaEditLists
    @Environment(FeedbackCenter.self) private var feedback

    init(movie: Movie, client: any RadarrServicing, save: @escaping (MovieEditDraft, Bool) async -> Bool) {
        self.movie = movie
        self.client = client
        self.save = save
        _draft = State(initialValue: MovieEditDraft(movie: movie))
        let client = client
        _lists = State(initialValue: MediaEditLists(
            profiles: { () async throws(APIError) in try await client.qualityProfiles() },
            roots: { () async throws(APIError) in try await client.rootFolders() },
            tags: { () async throws(APIError) in try await client.tags() }
        ))
    }

    var body: some View {
        MediaEditSheet(title: "Edit Movie", hasChanges: !draft.isEmpty && hasFolder, pathChanged: draft.pathChanged, save: { await save(draft, $0) }) {
            Section {
                Toggle("Monitored", isOn: $draft.monitored)
                Picker("Minimum Availability", selection: $draft.minimumAvailability) {
                    if draft.minimumAvailability == nil { Text("Other").tag(MinimumAvailability?.none) }
                    ForEach(MinimumAvailability.allCases, id: \.self) { Text($0.label).tag(Optional($0)) }
                }
                Picker("Quality Profile", selection: $draft.qualityProfileID) {
                    ForEach(profileOptions) { Text($0.name).tag($0.id) }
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

    private func loadLists() async {
        await lists.load()
        if let error = lists.error { feedback.fail(error) }
    }
}
