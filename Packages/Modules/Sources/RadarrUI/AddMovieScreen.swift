import Core
import LibraryManagerCore
import LibraryManagerUI
import RadarrCore
import SharedUI
import SwiftUI

struct AddMovieScreen: View {
    let session: RadarrSession
    let onAdded: (Movie) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            AddMediaSearchScreen(
                prompt: "Search for a Movie",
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
                    AddMovieDetail(lookup: lookup, session: session) { movie in
                        onAdded(movie)
                        dismiss()
                    }
                }
            )
            .navigationTitle("Add Movie")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetCancelButton { dismiss() } }
            }
        }
    }
}

private struct AddMovieDetail: View {
    let lookup: MovieLookup
    let session: RadarrSession
    let onAdded: (Movie) -> Void

    @State private var options: AddMediaOptionsModel
    @AppStorage("add.radarr.minimumAvailability") private var availability: MinimumAvailability = .released
    @State private var isAdding = false
    @State private var addError: APIError?

    init(lookup: MovieLookup, session: RadarrSession, onAdded: @escaping (Movie) -> Void) {
        self.lookup = lookup
        self.session = session
        self.onAdded = onAdded
        let client = session.client
        _options = State(initialValue: AddMediaOptionsModel(
            loadProfiles: { () async throws(APIError) in try await client.qualityProfiles() },
            loadFolders: { () async throws(APIError) in try await client.rootFolders() },
            kindID: "radarr"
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
                Picker("Minimum Availability", selection: $availability) {
                    ForEach(MinimumAvailability.allCases, id: \.self) { Text($0.label).tag($0) }
                }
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
            let movie = try await session.client.add(
                lookup, qualityProfileID: profile, rootFolderPath: folder,
                monitored: options.monitored, minimumAvailability: availability, searchNow: options.searchNow
            )
            options.rememberSelection()
            onAdded(movie)
        } catch {
            addError = error
        }
    }
}

extension MinimumAvailability {
    var label: String {
        switch self {
        case .announced: "Announced"
        case .inCinemas: "In Cinemas"
        case .released: "Released"
        }
    }
}
