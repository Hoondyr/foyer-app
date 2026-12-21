import Core
import LibraryManagerCore
import LibraryManagerUI
import SharedUI
import SonarrCore
import SwiftUI

/// Edit Series: monitoring, new seasons, quality profile, type, season folders, path and tags.
struct SeriesEditForm: View {
    let series: Series
    let client: any SonarrServicing
    let save: (SeriesEditDraft, Bool) async -> Bool

    @State private var draft: SeriesEditDraft
    @State private var lists: MediaEditLists
    @Environment(FeedbackCenter.self) private var feedback

    init(series: Series, client: any SonarrServicing, save: @escaping (SeriesEditDraft, Bool) async -> Bool) {
        self.series = series
        self.client = client
        self.save = save
        _draft = State(initialValue: SeriesEditDraft(series: series))
        let client = client
        _lists = State(initialValue: MediaEditLists(
            profiles: { () async throws(APIError) in try await client.qualityProfiles() },
            roots: { () async throws(APIError) in try await client.rootFolders() },
            tags: { () async throws(APIError) in try await client.tags() }
        ))
    }

    var body: some View {
        MediaEditSheet(title: "Edit Series", hasChanges: !draft.isEmpty && hasFolder, pathChanged: draft.pathChanged, save: { await save(draft, $0) }) {
            Section {
                Toggle("Monitored", isOn: $draft.monitored)
                Picker("New Seasons", selection: $draft.monitorNewItems) {
                    ForEach(NewSeasonMonitoring.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            }
            Section {
                Picker("Quality Profile", selection: $draft.qualityProfileID) {
                    ForEach(profileOptions) { Text($0.name).tag($0.id) }
                }
                Picker("Series Type", selection: $draft.seriesType) {
                    ForEach(SeriesType.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Toggle("Season Folders", isOn: $draft.seasonFolder)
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
