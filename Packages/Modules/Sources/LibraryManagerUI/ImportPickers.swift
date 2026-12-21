import Core
import LibraryManagerCore
import SharedUI
import SwiftUI

/// The quality and language lists a picker chooses from, loaded on first use.
@MainActor
protocol QualityLanguageLists: AnyObject {
    var qualities: [QualityOption]? { get }
    var languages: [LanguageOption]? { get }
    var error: APIError? { get }
    func loadQualities() async
    func loadLanguages() async
}

/// Quality and language lists from any server that has them, for the file edit form.
@MainActor @Observable
final class QualityLanguageData: QualityLanguageLists {
    let source: any QualityLanguageSource
    private(set) var qualities: [QualityOption]?
    private(set) var languages: [LanguageOption]?
    private(set) var error: APIError?

    init(source: any QualityLanguageSource) {
        self.source = source
    }

    func loadQualities() async {
        guard qualities == nil else { return }
        do throws(APIError) { qualities = try await source.qualities() } catch { self.error = error }
    }

    func loadLanguages() async {
        guard languages == nil else { return }
        do throws(APIError) { languages = try await source.languages() } catch { self.error = error }
    }
}

/// The lists the manual import pickers choose from, loaded once per sheet and on first use.
@MainActor @Observable
final class ImportPickerData: QualityLanguageLists {
    let importer: any ManualImporting
    private(set) var qualities: [QualityOption]?
    private(set) var languages: [LanguageOption]?
    private(set) var media: [ImportMediaChoice]?
    private(set) var episodes: [Int: [ImportEpisode]] = [:]
    /// Lidarr: albums by artist id, tracks by edition (release) id.
    private(set) var albums: [Int: [ImportAlbum]] = [:]
    private(set) var tracks: [Int: [ImportEpisode]] = [:]
    private(set) var error: APIError?

    init(importer: any ManualImporting) {
        self.importer = importer
    }

    func loadQualities() async {
        guard qualities == nil else { return }
        do throws(APIError) { qualities = try await importer.qualities() } catch { self.error = error }
    }

    func loadLanguages() async {
        guard languages == nil else { return }
        do throws(APIError) { languages = try await importer.languages() } catch { self.error = error }
    }

    func loadMedia() async {
        guard media == nil else { return }
        do throws(APIError) { media = try await importer.mediaChoices() } catch { self.error = error }
    }

    func loadEpisodes(seriesID: Int) async {
        guard episodes[seriesID] == nil else { return }
        do throws(APIError) { episodes[seriesID] = try await importer.episodes(seriesID: seriesID) } catch { self.error = error }
    }

    func loadAlbums(artistID: Int) async {
        guard albums[artistID] == nil else { return }
        do throws(APIError) { albums[artistID] = try await importer.albums(artistID: artistID) } catch { self.error = error }
    }

    func loadTracks(releaseID: Int) async {
        guard tracks[releaseID] == nil else { return }
        do throws(APIError) { tracks[releaseID] = try await importer.tracks(releaseID: releaseID) } catch { self.error = error }
    }

    func seasons(seriesID: Int) -> [Int] {
        Array(Set((episodes[seriesID] ?? []).map(\.seasonNumber))).sorted()
    }
}

/// A spinner, an error, or the list once it has loaded.
struct PickerContent<Item, Content: View>: View {
    let items: [Item]?
    let error: APIError?
    @ViewBuilder let content: ([Item]) -> Content

    var body: some View {
        if let items {
            content(items)
        } else if let error {
            ContentUnavailableView("Couldn't Load", systemImage: "exclamationmark.triangle", description: Text(error.userMessage))
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Picks a series or movie from the library.
struct MediaPickerList: View {
    let kind: ImportKind
    let data: ImportPickerData
    let selectedID: Int?
    let onPick: (ImportMediaChoice) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        PickerContent(items: data.media, error: data.error) { choices in
            List(filtered(choices)) { choice in
                Button {
                    onPick(choice)
                    dismiss()
                } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(choice.title).foregroundStyle(.primary)
                            if let year = choice.year { Text(String(year)).font(.caption).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        if choice.id == selectedID { Image(systemName: "checkmark").foregroundStyle(.tint) }
                    }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always))
        }
        .navigationTitle(kind.mediaNoun)
        .navigationBarTitleDisplayMode(.inline)
        .task { await data.loadMedia() }
    }

    private func filtered(_ choices: [ImportMediaChoice]) -> [ImportMediaChoice] {
        let term = query.trimmingCharacters(in: .whitespaces)
        guard !term.isEmpty else { return choices }
        return choices.filter { $0.title.localizedStandardContains(term) }
    }
}

/// Picks one of an artist's albums (Lidarr).
struct AlbumPickerList: View {
    let data: ImportPickerData
    let artistID: Int
    let selectedID: Int?
    let onPick: (ImportAlbum) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        PickerContent(items: data.albums[artistID], error: data.error) { albums in
            List(filtered(albums)) { album in
                Button {
                    onPick(album)
                    dismiss()
                } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(album.title).foregroundStyle(.primary)
                            if let year = album.year { Text(String(year)).font(.caption).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        if album.id == selectedID { Image(systemName: "checkmark").foregroundStyle(.tint) }
                    }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always))
            .overlay {
                if albums.isEmpty { ContentUnavailableView("No Albums", systemImage: "square.stack") }
            }
        }
        .navigationTitle("Album")
        .navigationBarTitleDisplayMode(.inline)
        .task { await data.loadAlbums(artistID: artistID) }
    }

    private func filtered(_ albums: [ImportAlbum]) -> [ImportAlbum] {
        let term = query.trimmingCharacters(in: .whitespaces)
        guard !term.isEmpty else { return albums }
        return albums.filter { $0.title.localizedStandardContains(term) }
    }
}

/// Picks one quality.
struct QualityPickerList: View {
    let data: any QualityLanguageLists
    let selectedID: Int?
    let onPick: (QualityOption) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        PickerContent(items: data.qualities, error: data.error) { qualities in
            List(qualities) { quality in
                Button {
                    onPick(quality)
                    dismiss()
                } label: {
                    HStack {
                        Text(quality.name).foregroundStyle(.primary)
                        Spacer()
                        if quality.id == selectedID { Image(systemName: "checkmark").foregroundStyle(.tint) }
                    }
                }
            }
        }
        .navigationTitle("Quality")
        .navigationBarTitleDisplayMode(.inline)
        .task { await data.loadQualities() }
    }
}

/// Picks any number of languages.
struct LanguagePickerList: View {
    let data: any QualityLanguageLists
    @Binding var selection: Set<Int>
    /// For a file on disk: leaves out "Any" and "Original", which only make sense in profiles.
    var filesOnly = false

    var body: some View {
        PickerContent(items: data.languages.map { filesOnly ? LanguageOption.forFiles($0) : $0 }, error: data.error) { languages in
            List(languages) { language in
                Button {
                    selection = LanguageOption.toggling(language.id, in: selection)
                } label: {
                    HStack {
                        Text(language.name).foregroundStyle(.primary)
                        Spacer()
                        if selection.contains(language.id) { Image(systemName: "checkmark").foregroundStyle(.tint) }
                    }
                }
            }
        }
        .navigationTitle("Languages")
        .navigationBarTitleDisplayMode(.inline)
        .task { await data.loadLanguages() }
    }
}
