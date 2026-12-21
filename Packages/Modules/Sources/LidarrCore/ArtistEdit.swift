import Core
import Foundation

/// The Edit Artist form's state. Only fields that differ from the artist are written back.
public struct ArtistEditDraft: Equatable, Sendable {
    public var monitored: Bool
    public var monitorNewItems: NewAlbumMonitoring
    public var qualityProfileID: Int
    public var metadataProfileID: Int
    public var path: String
    public var tagIDs: Set<Int>
    private let original: Artist

    public init(artist: Artist) {
        original = artist
        monitored = artist.monitored
        monitorNewItems = artist.monitorNewItems
        qualityProfileID = artist.qualityProfileId
        metadataProfileID = artist.metadataProfileId
        path = artist.path ?? ""
        tagIDs = Set(artist.tags)
    }

    public var pathChanged: Bool { path != (original.path ?? "") }

    public var isEmpty: Bool {
        monitored == original.monitored && monitorNewItems == original.monitorNewItems
            && qualityProfileID == original.qualityProfileId && metadataProfileID == original.metadataProfileId
            && !pathChanged && tagIDs == Set(original.tags)
    }

    /// The server's artist JSON with only the changed keys replaced.
    public func apply(to raw: JSONValue) -> JSONValue {
        var raw = raw
        if monitored != original.monitored { raw["monitored"] = .bool(monitored) }
        if monitorNewItems != original.monitorNewItems { raw["monitorNewItems"] = .string(monitorNewItems.rawValue) }
        if qualityProfileID != original.qualityProfileId { raw["qualityProfileId"] = .number(Double(qualityProfileID)) }
        if metadataProfileID != original.metadataProfileId { raw["metadataProfileId"] = .number(Double(metadataProfileID)) }
        if pathChanged { raw["path"] = .string(path) }
        if tagIDs != Set(original.tags) { raw["tags"] = .array(tagIDs.sorted().map { .number(Double($0)) }) }
        return raw
    }
}

/// What Add Artist sends besides the search result.
public struct ArtistAddOptions: Equatable, Sendable {
    public var qualityProfileID: Int
    public var metadataProfileID: Int
    public var rootFolderPath: String
    public var monitor: AlbumMonitorOption
    public var monitorNewItems: NewAlbumMonitoring
    public var tags: [Int]
    public var searchNow: Bool

    public init(
        qualityProfileID: Int, metadataProfileID: Int, rootFolderPath: String, monitor: AlbumMonitorOption,
        monitorNewItems: NewAlbumMonitoring, tags: [Int] = [], searchNow: Bool
    ) {
        self.qualityProfileID = qualityProfileID
        self.metadataProfileID = metadataProfileID
        self.rootFolderPath = rootFolderPath
        self.monitor = monitor
        self.monitorNewItems = monitorNewItems
        self.tags = tags
        self.searchNow = searchNow
    }
}
