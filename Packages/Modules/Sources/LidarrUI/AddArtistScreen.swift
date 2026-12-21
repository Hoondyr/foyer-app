import Core
import LibraryManagerCore
import LibraryManagerUI
import LidarrCore
import SharedUI
import SwiftUI

/// The "Add Artist" sheet: search artists, pick one, choose options, add.
struct AddArtistScreen: View {
    let session: LidarrSession
    let onAdded: (Artist) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            AddMediaSearchScreen(
                prompt: "Search for an Artist",
                search: { [client = session.client] term async throws(APIError) in try await client.lookup(term: term) },
                isInLibrary: { $0.existingID != nil },
                row: { lookup in
                    SearchResultRow(
                        title: lookup.artistName, year: nil, overview: Self.summary(lookup),
                        poster: LidarrCovers.lookupPoster(lookup, connection: session.connection),
                        inLibrary: lookup.existingID != nil
                    )
                },
                detail: { lookup in
                    AddArtistDetail(lookup: lookup, session: session) { artist in
                        onAdded(artist)
                        dismiss()
                    }
                }
            )
            .navigationTitle("Add Artist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetCancelButton { dismiss() } }
            }
        }
    }

    /// "Icelandic band · Group", then the overview, so two artists of one name can be told apart.
    static func summary(_ lookup: ArtistLookup) -> String? {
        let lead = [lookup.disambiguation, lookup.artistType].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        let parts = [lead.isEmpty ? nil : lead, lookup.overview].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }
}

private struct AddArtistDetail: View {
    let lookup: ArtistLookup
    let session: LidarrSession
    let onAdded: (Artist) -> Void

    @State private var model: ArtistAddModel
    @AppStorage("add.lidarr.monitor") private var monitor: AlbumMonitorOption = .all
    @AppStorage("add.lidarr.monitorNew") private var monitorNew: NewAlbumMonitoring = .all
    @State private var isAdding = false
    @State private var addError: APIError?

    init(lookup: ArtistLookup, session: LidarrSession, onAdded: @escaping (Artist) -> Void) {
        self.lookup = lookup
        self.session = session
        self.onAdded = onAdded
        _model = State(initialValue: ArtistAddModel(client: session.client))
    }

    var body: some View {
        Form {
            Section {
                AddMediaHeader(
                    title: lookup.artistName, year: nil, overview: AddArtistScreen.summary(lookup),
                    poster: LidarrCovers.lookupPoster(lookup, connection: session.connection)
                )
            }
            AddMediaOptionsForm(model: model.options) {
                Picker("Metadata Profile", selection: $model.selectedMetadataProfileID) {
                    ForEach(model.metadataProfiles) { Text($0.name).tag(Optional($0.id)) }
                }
                Picker("Monitor", selection: $monitor) {
                    ForEach(AlbumMonitorOption.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Picker("Monitor New Albums", selection: $monitorNew) {
                    ForEach(NewAlbumMonitoring.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            }
            if let error = model.metadataError {
                Section {
                    Label(error.userMessage, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                }
            }
            if let addError {
                Section {
                    Label(addError.userMessage, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                }
            }
        }
        .navigationTitle(lookup.artistName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if isAdding {
                    ProgressView()
                } else {
                    Button("Add") { Task { await add() } }
                        .disabled(!model.canSubmit)
                }
            }
        }
        .task { if model.options.profiles.isEmpty || model.metadataProfiles.isEmpty { await model.load() } }
    }

    private func add() async {
        guard let options = model.addOptions(monitor: monitor, monitorNewItems: monitorNew) else { return }
        isAdding = true
        defer { isAdding = false }
        do throws(APIError) {
            let artist = try await session.client.add(lookup, options: options)
            model.rememberSelection()
            onAdded(artist)
        } catch {
            addError = error
        }
    }
}
