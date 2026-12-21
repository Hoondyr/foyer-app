import Core
import Foundation
import LibraryManagerCore

/// One change applied to many artists through `PUT artist/editor`. Only non-nil fields are sent.
public struct ArtistBulkEdit: Equatable, Sendable {
    public var monitored: Bool?
    public var monitorNewItems: NewAlbumMonitoring?
    public var qualityProfileID: Int?
    public var metadataProfileID: Int?
    public var rootFolderPath: String?
    public var moveFiles: Bool?
    public var tags: [Int]?
    public var applyTags: TagMode?

    public init(
        monitored: Bool? = nil, monitorNewItems: NewAlbumMonitoring? = nil, qualityProfileID: Int? = nil, metadataProfileID: Int? = nil,
        rootFolderPath: String? = nil, moveFiles: Bool? = nil, tags: [Int]? = nil, applyTags: TagMode? = nil
    ) {
        self.monitored = monitored
        self.monitorNewItems = monitorNewItems
        self.qualityProfileID = qualityProfileID
        self.metadataProfileID = metadataProfileID
        self.rootFolderPath = rootFolderPath
        self.moveFiles = moveFiles
        self.tags = tags
        self.applyTags = applyTags
    }

    public func body(ids: [Int]) -> JSONValue {
        var body: [String: JSONValue] = ["artistIds": .array(ids.map { .number(Double($0)) })]
        if let monitored { body["monitored"] = .bool(monitored) }
        if let monitorNewItems { body["monitorNewItems"] = .string(monitorNewItems.rawValue) }
        if let qualityProfileID { body["qualityProfileId"] = .number(Double(qualityProfileID)) }
        if let metadataProfileID { body["metadataProfileId"] = .number(Double(metadataProfileID)) }
        if let rootFolderPath { body["rootFolderPath"] = .string(rootFolderPath) }
        if let moveFiles { body["moveFiles"] = .bool(moveFiles) }
        if let tags {
            body["tags"] = .array(tags.map { .number(Double($0)) })
            body["applyTags"] = .string((applyTags ?? .add).rawValue)
        }
        return .object(body)
    }
}
