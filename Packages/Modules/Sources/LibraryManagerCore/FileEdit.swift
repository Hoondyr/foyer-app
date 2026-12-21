import Core
import Foundation

/// The fields a user changed on one or more files. `nil` means leave that field as each file has it.
public struct FileEdit: Equatable, Sendable {
    public var quality: QualityOption?
    public var languages: [LanguageOption]?
    public var releaseGroup: String?
    public var releaseType: FileReleaseType?

    public init(quality: QualityOption? = nil, languages: [LanguageOption]? = nil, releaseGroup: String? = nil, releaseType: FileReleaseType? = nil) {
        self.quality = quality
        self.languages = languages
        self.releaseGroup = releaseGroup
        self.releaseType = releaseType
    }

    public var isEmpty: Bool { quality == nil && languages == nil && releaseGroup == nil && releaseType == nil }

    /// The server's file JSON with only the edited fields replaced. The quality's revision
    /// (Proper, Repack) stays as the server sent it.
    public func apply(to file: JSONValue) -> JSONValue {
        var file = file
        if let quality {
            var model = quality.modelJSON
            if case .object? = file["quality"] { model = file["quality"]! }
            model["quality"] = quality.raw
            file["quality"] = model
        }
        if let languages {
            file["languages"] = .array(languages.map { .object(["id": .number(Double($0.id)), "name": .string($0.name)]) })
        }
        if let releaseGroup { file["releaseGroup"] = .string(releaseGroup) }
        if let releaseType { file["releaseType"] = .string(releaseType.rawValue) }
        return file
    }
}

/// The edit form's state for one or more files. Each field starts at the value every file
/// shares, or `nil` ("Unchanged") when they differ.
public struct FileEditDraft: Equatable, Sendable {
    public var qualityID: Int?
    public var languageIDs: Set<Int>?
    public var releaseGroup: String?
    public var releaseType: FileReleaseType?
    private let start: Start

    private struct Start: Equatable, Sendable {
        let qualityID: Int?
        let languageIDs: Set<Int>?
        let releaseGroup: String?
        /// True when every file has the same group, including none at all.
        let releaseGroupShared: Bool
        let releaseType: FileReleaseType?
    }

    public init(files: [MediaFile]) {
        func shared<T: Equatable>(_ value: (MediaFile) -> T) -> T? {
            guard let first = files.first.map(value), files.allSatisfy({ value($0) == first }) else { return nil }
            return first
        }
        start = Start(
            qualityID: shared(\.qualityID) ?? nil,
            languageIDs: shared { Set($0.languageIDs) },
            releaseGroup: shared(\.releaseGroup) ?? nil,
            releaseGroupShared: Set(files.map(\.releaseGroup)).count <= 1,
            releaseType: shared(\.releaseType) ?? nil
        )
        qualityID = start.qualityID
        languageIDs = start.languageIDs
        releaseGroup = start.releaseGroup
        releaseType = start.releaseType
    }

    public enum Field: Sendable {
        case quality, languages, releaseGroup, releaseType
    }

    /// Whether a field differs from where it started.
    public func isChanged(_ field: Field) -> Bool {
        switch field {
        case .quality: qualityID != start.qualityID
        case .languages: languageIDs != start.languageIDs
        // Spaces around the group aren't a change: they're trimmed when saving.
        case .releaseGroup: changedReleaseGroup != nil
        case .releaseType: releaseType != start.releaseType
        }
    }

    /// The trimmed group to save, or nil when it's no change. Spaces around it aren't a change,
    /// and an empty group on files that have none leaves them unset. On files whose groups
    /// differ, an empty group clears it on all of them.
    private var changedReleaseGroup: String? {
        guard let releaseGroup else { return nil }
        let trimmed = releaseGroup.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty, start.releaseGroup == nil, start.releaseGroupShared { return nil }
        return trimmed == start.releaseGroup ? nil : trimmed
    }

    /// Puts a field back where it started: the shared value, or "Unchanged" when the files differ.
    public mutating func reset(_ field: Field) {
        switch field {
        case .quality: qualityID = start.qualityID
        case .languages: languageIDs = start.languageIDs
        case .releaseGroup: releaseGroup = start.releaseGroup
        case .releaseType: releaseType = start.releaseType
        }
    }

    /// Only the fields that differ from where they started.
    public func edit(qualities: [QualityOption], languages: [LanguageOption]) -> FileEdit {
        var edit = FileEdit()
        if let qualityID, qualityID != start.qualityID {
            edit.quality = qualities.first { $0.id == qualityID }
        }
        if let languageIDs, languageIDs != start.languageIDs {
            edit.languages = languages.filter { languageIDs.contains($0.id) }
        }
        edit.releaseGroup = changedReleaseGroup
        if let releaseType, releaseType != start.releaseType { edit.releaseType = releaseType }
        return edit
    }
}
