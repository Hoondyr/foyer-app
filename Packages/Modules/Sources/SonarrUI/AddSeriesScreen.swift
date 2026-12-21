import Core
import LibraryManagerCore
import LibraryManagerUI
import SharedUI
import SonarrCore
import SwiftUI

/// The "Add Series" sheet: search, pick a result, choose options, add.
struct AddSeriesScreen: View {
    let session: SonarrSession
    let onAdded: (Series) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            AddMediaSearchScreen(
                prompt: "Search for a Series",
                search: { [client = session.client] term async throws(APIError) in try await client.lookup(term: term) },
                isInLibrary: { $0.existingID != nil },
                row: { lookup in
                    SearchResultRow(
                        title: lookup.title, year: lookup.year, overview: lookup.overview,
                        poster: CoverImages.source(lookup.images, type: .poster, connection: session.connection),
                        inLibrary: lookup.existingID != nil
                    )
                },
                detail: { lookup in
                    AddSeriesDetail(lookup: lookup, session: session) { series in
                        onAdded(series)
                        dismiss()
                    }
                }
            )
            .navigationTitle("Add Series")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetCancelButton { dismiss() } }
            }
        }
    }
}

private struct AddSeriesDetail: View {
    let lookup: SeriesLookup
    let session: SonarrSession
    let onAdded: (Series) -> Void

    @State private var options: AddMediaOptionsModel
    @AppStorage("add.sonarr.monitor") private var monitor: MonitorOption = .all
    @AppStorage("add.sonarr.seasonFolder") private var seasonFolder = true
    @State private var isAdding = false
    @State private var addError: APIError?

    init(lookup: SeriesLookup, session: SonarrSession, onAdded: @escaping (Series) -> Void) {
        self.lookup = lookup
        self.session = session
        self.onAdded = onAdded
        let client = session.client
        _options = State(initialValue: AddMediaOptionsModel(
            loadProfiles: { () async throws(APIError) in try await client.qualityProfiles() },
            loadFolders: { () async throws(APIError) in try await client.rootFolders() },
            kindID: "sonarr"
        ))
    }

    var body: some View {
        Form {
            Section {
                AddMediaHeader(
                    title: lookup.title, year: lookup.year, overview: lookup.overview,
                    poster: CoverImages.source(lookup.images, type: .poster, connection: session.connection)
                )
            }
            AddMediaOptionsForm(model: options) {
                Picker("Monitor", selection: $monitor) {
                    ForEach(MonitorOption.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Toggle("Season Folders", isOn: $seasonFolder)
            }
            if let addError {
                Section {
                    Label(addError.userMessage, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                }
            }
        }
        .navigationTitle(lookup.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if isAdding {
                    ProgressView()
                } else {
                    Button("Add") { Task { await add() } }
                        .disabled(!options.canSubmit)
                }
            }
        }
        .task { if options.profiles.isEmpty { await options.load() } }
    }

    private func add() async {
        guard let profile = options.selectedProfileID, let folder = options.selectedFolderPath else { return }
        isAdding = true
        defer { isAdding = false }
        do throws(APIError) {
            let series = try await session.client.add(
                lookup, qualityProfileID: profile, rootFolderPath: folder,
                monitor: options.monitored ? monitor : .none, seasonFolder: seasonFolder, searchNow: options.searchNow
            )
            options.rememberSelection()
            onAdded(series)
        } catch {
            addError = error
        }
    }
}

extension MonitorOption {
    var label: String {
        switch self {
        case .all: "All Episodes"
        case .future: "Future Episodes"
        case .missing: "Missing Episodes"
        case .existing: "Existing Episodes"
        case .firstSeason: "First Season"
        case .lastSeason: "Latest Season"
        case .pilot: "Pilot Only"
        case .none: "None"
        }
    }
}
