import Core
import LibraryManagerCore
import SharedUI
import SwiftUI

/// Edits one file's match, quality, languages and release group. Saving hands back only what changed.
struct ImportFileEditor: View {
    let file: ManualImportFile
    let kind: ImportKind
    let data: ImportPickerData
    /// Asks the server to check the file again, as the web UI does once a series is picked.
    let recheck: @MainActor (ManualImportFile) async -> ManualImportFile?
    let onSave: ([ImportEdit]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var media: ImportMediaChoice?
    @State private var season: Int?
    @State private var album: ImportAlbum?
    @State private var episodeIDs: Set<Int>
    @State private var quality: QualityOption?
    @State private var languageIDs: Set<Int>
    @State private var releaseGroup: String
    /// The series being matched against the filename, while the server checks it.
    @State private var matchingID: Int?
    /// Episodes the server matched, in case the series' episode list hasn't loaded yet.
    @State private var matchedEpisodes: [ImportEpisode] = []

    init(
        file: ManualImportFile, kind: ImportKind, data: ImportPickerData,
        recheck: @escaping @MainActor (ManualImportFile) async -> ManualImportFile?,
        onSave: @escaping ([ImportEdit]) -> Void
    ) {
        self.file = file
        self.kind = kind
        self.data = data
        self.recheck = recheck
        self.onSave = onSave
        _media = State(initialValue: file.mediaID.map { ImportMediaChoice(id: $0, title: file.mediaTitle ?? "", year: file.mediaYear) })
        _season = State(initialValue: file.seasonNumber)
        _album = State(initialValue: file.albumID.map { ImportAlbum(id: $0, title: file.albumTitle ?? "", year: nil) })
        _episodeIDs = State(initialValue: Set(file.episodes.map(\.id)))
        _languageIDs = State(initialValue: file.languageIDs)
        _releaseGroup = State(initialValue: file.releaseGroup ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(file.relativePath).font(.subheadline).textSelection(.enabled)
                    if !file.rejections.isEmpty {
                        ForEach(file.rejections, id: \.self) { reason in
                            HStack(alignment: .firstTextBaseline, spacing: 4) {
                                Image(systemName: "xmark.octagon")
                                Text(reason)
                            }
                            .font(.footnote)
                            .foregroundStyle(.red)
                        }
                    }
                }

                Section("Match") {
                    NavigationLink {
                        MediaPickerList(kind: kind, data: data, selectedID: media?.id) { choice in
                            if choice.id != media?.id {
                                media = choice
                                season = nil
                                album = nil
                                episodeIDs = []
                                if kind == .series { Task { await match(seriesID: choice.id) } }
                            }
                        }
                    } label: {
                        LabeledContent(kind.mediaNoun, value: mediaText)
                    }
                    if kind == .series, let seriesID = media?.id {
                        seasonAndEpisodes(seriesID: seriesID)
                    }
                    if kind == .artist, let artistID = media?.id {
                        albumAndTracks(artistID: artistID)
                    }
                }

                Section("Details") {
                    NavigationLink {
                        QualityPickerList(data: data, selectedID: quality?.id ?? file.qualityID) { quality = $0 }
                    } label: {
                        LabeledContent("Quality", value: quality?.name ?? file.qualityName)
                    }
                    if kind != .artist {
                        NavigationLink {
                            LanguagePickerList(data: data, selection: $languageIDs)
                        } label: {
                            LabeledContent("Languages", value: languageText)
                        }
                    }
                    TextField("Release Group", text: $releaseGroup)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                }
            }
            .navigationTitle("Edit File")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetCancelButton { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(edits)
                        dismiss()
                    }
                }
            }
            .task {
                if kind != .artist { await data.loadLanguages() }
                if let seriesID = media?.id, kind == .series { await data.loadEpisodes(seriesID: seriesID) }
            }
            .task(id: media?.id) {
                if kind == .series, let seriesID = media?.id { await data.loadEpisodes(seriesID: seriesID) }
                if kind == .artist, let artistID = media?.id { await data.loadAlbums(artistID: artistID) }
            }
            .task(id: album?.id) {
                if kind == .artist, let releaseID = editionID { await data.loadTracks(releaseID: releaseID) }
            }
        }
    }

    @ViewBuilder
    private func seasonAndEpisodes(seriesID: Int) -> some View {
        let seasons = data.seasons(seriesID: seriesID)
        if matchingID == seriesID {
            LabeledContent("Episodes") { ProgressView() }
        } else {
            seasonPicker(seriesID: seriesID, seasons: seasons)
        }
    }

    @ViewBuilder
    private func seasonPicker(seriesID: Int, seasons: [Int]) -> some View {
        Picker("Season", selection: Binding(get: { season ?? -1 }, set: { newValue in
            guard newValue != season else { return }
            season = newValue
            episodeIDs = []
        })) {
            if season == nil { Text("Choose").tag(-1) }
            ForEach(seasons, id: \.self) { number in
                Text(number == 0 ? "Specials" : "Season \(number)").tag(number)
            }
        }
        if let season {
            NavigationLink {
                EpisodePickerList(
                    episodes: (data.episodes[seriesID] ?? []).filter { $0.seasonNumber == season },
                    selection: $episodeIDs
                )
            } label: {
                LabeledContent("Episodes", value: episodeText(seriesID: seriesID))
            }
        }
    }

    /// Fills season, episodes, quality, languages and release group from the server's parse of
    /// the filename for the picked series. Anything the user set meanwhile is kept.
    private func match(seriesID: Int) async {
        var asked = file
        asked.mediaID = seriesID
        asked.seasonNumber = nil
        asked.episodes = []
        matchingID = seriesID
        defer { if matchingID == seriesID { matchingID = nil } }
        guard let reply = await recheck(asked), reply.mediaID == seriesID, media?.id == seriesID else { return }
        if season == nil, let number = reply.seasonNumber {
            season = number
            if episodeIDs.isEmpty {
                matchedEpisodes = reply.episodes
                episodeIDs = Set(reply.episodes.filter { $0.seasonNumber == number }.map(\.id))
            }
        }
        if quality == nil, (file.qualityID ?? 0) == 0, let raw = reply.quality?["quality"],
           case let .number(id)? = raw["id"], case let .string(name)? = raw["name"], id != 0 {
            quality = QualityOption(id: Int(id), name: name, raw: raw)
        }
        if languageIDs.isSubset(of: [LanguageOption.unknownID]), !reply.languageIDs.isEmpty {
            languageIDs = reply.languageIDs
        }
        if releaseGroup.isEmpty, let group = reply.releaseGroup { releaseGroup = group }
    }

    /// Lidarr: the album, then its tracks. A new album leaves the tracks to the server's re-check.
    @ViewBuilder
    private func albumAndTracks(artistID: Int) -> some View {
        NavigationLink {
            AlbumPickerList(data: data, artistID: artistID, selectedID: album?.id) { choice in
                guard choice.id != album?.id else { return }
                album = choice
                episodeIDs = []
            }
        } label: {
            LabeledContent("Album", value: album.map { $0.title.isEmpty ? "#\($0.id)" : $0.title } ?? "Choose")
        }
        if let releaseID = editionID {
            NavigationLink {
                EpisodePickerList(episodes: data.tracks[releaseID] ?? file.episodes, selection: $episodeIDs, noun: "Track")
            } label: {
                LabeledContent("Tracks", value: trackText(releaseID: releaseID))
            }
        } else if album != nil {
            // The server picks the edition and matches the tracks when the file is checked again.
            LabeledContent("Tracks", value: "Matched after saving")
        }
    }

    /// The edition the server matched, while the album is still the file's own.
    private var editionID: Int? {
        guard let album, album.id == file.albumID, media?.id == file.mediaID else { return nil }
        return file.albumReleaseID
    }

    private func trackText(releaseID: Int) -> String {
        let all = data.tracks[releaseID] ?? file.episodes
        let numbers = all.filter { episodeIDs.contains($0.id) }.map(\.episodeNumber).sorted()
        return numbers.isEmpty ? "None" : numbers.map(String.init).joined(separator: ", ")
    }

    /// Where the chosen episodes (or tracks) come from.
    private var episodePool: [ImportEpisode] {
        let loaded = kind == .artist ? editionID.flatMap { data.tracks[$0] } : media.flatMap { data.episodes[$0.id] }
        return (loaded ?? []) + matchedEpisodes + file.episodes
    }

    private var mediaText: String {
        guard let media else { return "Choose" }
        return media.title.isEmpty ? "#\(media.id)" : media.title
    }

    private var languageText: String {
        guard let languages = data.languages else { return file.languageNames.joined(separator: ", ") }
        let names = languages.filter { languageIDs.contains($0.id) }.map(\.name)
        return names.isEmpty ? "None" : names.joined(separator: ", ")
    }

    private func episodeText(seriesID: Int) -> String {
        let all = data.episodes[seriesID] ?? (matchedEpisodes + file.episodes)
        let numbers = all.filter { episodeIDs.contains($0.id) }.map(\.episodeNumber).sorted()
        return numbers.isEmpty ? "None" : numbers.map { "E\($0)" }.joined(separator: ", ")
    }

    /// What changed, in the order the model applies them (a new match clears season and episodes).
    private var edits: [ImportEdit] {
        var edits: [ImportEdit] = []
        if let media, media.id != file.mediaID {
            edits.append(.media(id: media.id, title: media.title, year: media.year))
        }
        if let season, season != file.seasonNumber || media?.id != file.mediaID {
            edits.append(.season(season))
        }
        if kind == .artist, let album, album.id != file.albumID || media?.id != file.mediaID {
            edits.append(.album(id: album.id, title: album.title))
        }
        if episodeIDs != Set(file.episodes.map(\.id)) || !edits.isEmpty, !episodeIDs.isEmpty {
            let pool = episodePool
            var seen = Set<Int>()
            let chosen = pool.filter { episodeIDs.contains($0.id) && seen.insert($0.id).inserted }
            edits.append(.episodes(chosen))
        } else if episodeIDs.isEmpty, !file.episodes.isEmpty, edits.isEmpty {
            edits.append(.episodes([]))
        }
        if let quality, quality.id != file.qualityID {
            edits.append(.quality(quality))
        }
        if languageIDs != file.languageIDs, let languages = data.languages {
            edits.append(.languages(languages.filter { languageIDs.contains($0.id) }))
        }
        if releaseGroup.trimmingCharacters(in: .whitespaces) != (file.releaseGroup ?? "") {
            edits.append(.releaseGroup(releaseGroup))
        }
        return edits
    }
}

/// Picks any number of episodes from one season (or tracks from one album).
struct EpisodePickerList: View {
    let episodes: [ImportEpisode]
    @Binding var selection: Set<Int>
    var noun = "Episode"

    var body: some View {
        List(episodes.sorted { $0.episodeNumber < $1.episodeNumber }) { episode in
            Button {
                if selection.contains(episode.id) { selection.remove(episode.id) } else { selection.insert(episode.id) }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: selection.contains(episode.id) ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(selection.contains(episode.id) ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(noun) \(episode.episodeNumber)").foregroundStyle(.primary)
                        if let title = episode.title { Text(title).font(.caption).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    if episode.hasFile {
                        Text("Has file").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .overlay {
            if episodes.isEmpty { ContentUnavailableView("No \(noun)s", systemImage: noun == "Track" ? "music.note" : "tv") }
        }
        .navigationTitle("\(noun)s")
        .navigationBarTitleDisplayMode(.inline)
    }
}
