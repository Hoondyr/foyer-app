import Core
import Foundation
import LibraryManagerCore

/// One change applied to many series through `PUT series/editor`. Only non-nil fields are sent.
public struct SeriesBulkEdit: Equatable, Sendable {
    public var monitored: Bool?
    public var qualityProfileID: Int?
    public var seriesType: SeriesType?
    public var seasonFolder: Bool?
    public var rootFolderPath: String?
    public var moveFiles: Bool?
    public var tags: [Int]?
    public var applyTags: TagMode?

    public init(
        monitored: Bool? = nil, qualityProfileID: Int? = nil, seriesType: SeriesType? = nil, seasonFolder: Bool? = nil,
        rootFolderPath: String? = nil, moveFiles: Bool? = nil, tags: [Int]? = nil, applyTags: TagMode? = nil
    ) {
        self.monitored = monitored
        self.qualityProfileID = qualityProfileID
        self.seriesType = seriesType
        self.seasonFolder = seasonFolder
        self.rootFolderPath = rootFolderPath
        self.moveFiles = moveFiles
        self.tags = tags
        self.applyTags = applyTags
    }

    public func body(ids: [Int]) -> JSONValue {
        var body: [String: JSONValue] = ["seriesIds": .array(ids.map { .number(Double($0)) })]
        if let monitored { body["monitored"] = .bool(monitored) }
        if let qualityProfileID { body["qualityProfileId"] = .number(Double(qualityProfileID)) }
        if let seriesType { body["seriesType"] = .string(seriesType.rawValue) }
        if let seasonFolder { body["seasonFolder"] = .bool(seasonFolder) }
        if let rootFolderPath { body["rootFolderPath"] = .string(rootFolderPath) }
        if let moveFiles { body["moveFiles"] = .bool(moveFiles) }
        if let tags {
            body["tags"] = .array(tags.map { .number(Double($0)) })
            body["applyTags"] = .string((applyTags ?? .add).rawValue)
        }
        return .object(body)
    }
}
