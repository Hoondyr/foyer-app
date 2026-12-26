import Core
import Foundation

/// One change the user makes to one or more files.
public enum ImportEdit: Sendable {
    case media(id: Int, title: String, year: Int?)
    case season(Int)
    /// Lidarr: the album, by id. The server then picks the edition and matches the tracks.
    case album(id: Int, title: String)
    case episodes([ImportEpisode])
    case quality(QualityOption)
    case languages([LanguageOption])
    case releaseGroup(String)
}

/// The files of one download, which of them will be imported, and the edits made to them.
public struct ManualImportModel: Sendable {
    public let kind: ImportKind
    public private(set) var files: [ManualImportFile]
    public var selection: Set<String>
    public var mode: ImportMode = .copy

    /// Nothing starts selected, as in Sonarr's own Manual Import. A file
    /// becomes selected when a re-check comes back clean.
    public init(kind: ImportKind, files: [ManualImportFile]) {
        self.kind = kind
        self.files = files
        selection = []
    }

    /// The files to list: A to Z by name (as the web UI sorts them), narrowed to those whose
    /// name or match contains `query`.
    public func shownFiles(matching query: String) -> [ManualImportFile] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let sorted = files.sorted { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }
        guard !term.isEmpty else { return sorted }
        return sorted.filter { $0.relativePath.localizedStandardContains(term) || $0.matchLine(kind).localizedStandardContains(term) }
    }

    public var selectedFiles: [ManualImportFile] { files.filter { selection.contains($0.id) } }
    public var selectedWithProblems: [ManualImportFile] { selectedFiles.filter { !$0.rejections.isEmpty } }
    /// Selected files the server can't import yet: no series or movie, or (for series) no episodes.
    public var blockedFiles: [ManualImportFile] {
        selectedFiles.filter(isBlocked)
    }

    private func isBlocked(_ file: ManualImportFile) -> Bool {
        switch kind {
        case .movie: file.mediaID == nil
        case .series: file.mediaID == nil || file.seasonNumber == nil || file.episodes.isEmpty
        case .artist: file.mediaID == nil || file.albumID == nil || file.albumReleaseID == nil || file.episodes.isEmpty
        }
    }

    /// Why Import is disabled, when some selected files still need a match.
    public var blockReason: String? {
        let count = blockedFiles.count
        guard count > 0 else { return nil }
        let files = count == 1 ? "1 file" : "\(count) files"
        switch kind {
        case .series: return "Pick episodes for \(files)"
        case .movie: return "Pick a movie for \(files)"
        case .artist:
            let waiting = blockedFiles.allSatisfy { $0.mediaID != nil && $0.albumID != nil && $0.albumReleaseID == nil }
            return waiting ? "Waiting for Lidarr to match \(files)" : "Pick tracks for \(files)"
        }
    }

    public var canImport: Bool { !selection.isEmpty && blockedFiles.isEmpty }

    /// Manual Import's subtitle: "3 of 136 selected · Hardlink/Copy".
    public var statusLine: String {
        "\(selection.count) of \(files.count) selected · \(mode.shortTitle)"
    }

    public var importTitle: String {
        switch selection.count {
        case 0: "Import Files"
        case 1: "Import 1 File"
        case let count: "Import \(count) Files"
        }
    }

    public mutating func toggle(_ id: String) {
        if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
    }

    public mutating func selectAll() { selection = Set(files.map(\.id)) }
    /// Adds these files to the selection, such as the ones a search shows.
    public mutating func select(_ some: [ManualImportFile]) { selection.formUnion(some.map(\.id)) }
    public mutating func selectNone() { selection = [] }

    /// Applies an edit and returns the changed files, which should be re-checked with the server.
    @discardableResult
    public mutating func apply(_ edit: ImportEdit, to ids: Set<String>) -> [ManualImportFile] {
        var changed: [ManualImportFile] = []
        for index in files.indices where ids.contains(files[index].id) {
            Self.apply(edit, to: &files[index])
            changed.append(files[index])
        }
        return changed
    }

    private static func apply(_ edit: ImportEdit, to file: inout ManualImportFile) {
        switch edit {
        case let .media(id, title, year):
            file.mediaID = id
            file.mediaTitle = title
            file.mediaYear = year
            file.seasonNumber = nil
            file.albumID = nil
            file.albumTitle = nil
            file.albumReleaseID = nil
            file.episodes = []
        case let .album(id, title):
            file.albumID = id
            file.albumTitle = title
            file.albumReleaseID = nil
            file.episodes = []
        case let .season(number):
            file.seasonNumber = number
            file.episodes = []
        case let .episodes(episodes):
            file.episodes = episodes.sorted { $0.episodeNumber < $1.episodeNumber }
        case let .quality(option):
            file.quality = option.modelJSON
        case let .languages(languages):
            file.languages = .array(languages.map { .object(["id": .number(Double($0.id)), "name": .string($0.name)]) })
        case let .releaseGroup(group):
            let trimmed = group.trimmingCharacters(in: .whitespacesAndNewlines)
            file.releaseGroup = trimmed.isEmpty ? nil : trimmed
        }
    }

    /// Takes the server's re-check. Its rejections always win; its match only fills what the
    /// user left empty. A file that comes back clean becomes selected.
    public mutating func merge(rechecked: [ManualImportFile]) {
        for reply in rechecked {
            guard let index = files.firstIndex(where: { $0.path == reply.path }) else { continue }
            var file = files[index]
            file.rejections = reply.rejections
            if file.mediaID == nil {
                file.mediaID = reply.mediaID
                file.mediaTitle = reply.mediaTitle
                file.mediaYear = reply.mediaYear
            }
            if kind == .artist {
                if file.albumID == nil, file.mediaID == reply.mediaID {
                    file.albumID = reply.albumID
                    file.albumTitle = reply.albumTitle
                }
                if file.albumID == reply.albumID {
                    if file.albumReleaseID == nil, let release = reply.albumReleaseID {
                        // Tracks picked before the server chose an edition may be another
                        // edition's, so the edition's own matched tracks replace them.
                        file.albumReleaseID = release
                        file.episodes = reply.episodes
                    } else if file.episodes.isEmpty {
                        file.episodes = reply.episodes
                    }
                }
            } else {
                if file.seasonNumber == nil, file.mediaID == reply.mediaID { file.seasonNumber = reply.seasonNumber }
                if file.episodes.isEmpty, file.seasonNumber == reply.seasonNumber { file.episodes = reply.episodes }
            }
            // "Unknown" is what Sonarr sends for a file it didn't parse (a folder of over 100
            // files), so the re-check's parse replaces it.
            if file.quality == nil || file.qualityID == 0 { file.quality = reply.quality ?? file.quality }
            if file.languageIDs.isSubset(of: [LanguageOption.unknownID]), !reply.languageNames.isEmpty { file.languages = reply.languages }
            if file.releaseGroup == nil { file.releaseGroup = reply.releaseGroup }
            files[index] = file
            if reply.rejections.isEmpty { selection.insert(file.id) }
        }
    }

    /// Takes a re-check with files whose names the server couldn't read. Those keep the user's
    /// match and become selected once it is complete, as in the web UI. They keep a problem, so
    /// Import still asks first.
    public mutating func merge(_ result: RecheckResult) {
        merge(rechecked: result.files)
        for index in files.indices where result.unreadablePaths.contains(files[index].path) {
            files[index].rejections = ["Unable to parse file"]
            if !isBlocked(files[index]) { selection.insert(files[index].id) }
        }
    }
}

/// The words the feedback banner uses for a manual import.
public enum ImportFeedback {
    private static func files(_ count: Int) -> String { count == 1 ? "1 file" : "\(count) files" }

    public static func working(count: Int) -> String { "Importing \(files(count))…" }

    /// After a re-check: `problems` counts the changed files with rejections, `unreadable` those
    /// among them that only have a name the server can't read.
    public static func rechecked(problems: Int, unreadable: Int) -> String {
        switch problems {
        case 0: "Ready to import"
        case unreadable: unreadable == 1
            ? "File name not recognised, but you can import it"
            : "\(unreadable) file names not recognised, but you can import them"
        case 1: "1 file still has problems"
        default: "\(problems) files still have problems"
        }
    }

    public static func result(_ outcome: CommandOutcome?, count: Int) -> SearchFeedback.Result {
        switch outcome {
        case nil: .init(text: "Import started", isFailure: false)
        case .finished: .init(text: "Imported \(files(count))", isFailure: false)
        case let .failed(message): .init(text: "Import failed: \(message)", isFailure: true)
        case .stillRunning: .init(text: "Still importing on the server", isFailure: false)
        }
    }
}
