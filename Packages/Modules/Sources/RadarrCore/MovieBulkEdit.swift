import Core
import Foundation
import LibraryManagerCore

/// One change applied to many movies through `PUT movie/editor`. Only non-nil fields are sent.
public struct MovieBulkEdit: Equatable, Sendable {
    public var monitored: Bool?
    public var qualityProfileID: Int?
    public var minimumAvailability: MinimumAvailability?
    public var rootFolderPath: String?
    public var moveFiles: Bool?
    public var tags: [Int]?
    public var applyTags: TagMode?

    public init(
        monitored: Bool? = nil, qualityProfileID: Int? = nil, minimumAvailability: MinimumAvailability? = nil,
        rootFolderPath: String? = nil, moveFiles: Bool? = nil, tags: [Int]? = nil, applyTags: TagMode? = nil
    ) {
        self.monitored = monitored
        self.qualityProfileID = qualityProfileID
        self.minimumAvailability = minimumAvailability
        self.rootFolderPath = rootFolderPath
        self.moveFiles = moveFiles
        self.tags = tags
        self.applyTags = applyTags
    }

    public func body(ids: [Int]) -> JSONValue {
        var body: [String: JSONValue] = ["movieIds": .array(ids.map { .number(Double($0)) })]
        if let monitored { body["monitored"] = .bool(monitored) }
        if let qualityProfileID { body["qualityProfileId"] = .number(Double(qualityProfileID)) }
        if let minimumAvailability { body["minimumAvailability"] = .string(minimumAvailability.rawValue) }
        if let rootFolderPath { body["rootFolderPath"] = .string(rootFolderPath) }
        if let moveFiles { body["moveFiles"] = .bool(moveFiles) }
        if let tags {
            body["tags"] = .array(tags.map { .number(Double($0)) })
            body["applyTags"] = .string((applyTags ?? .add).rawValue)
        }
        return .object(body)
    }
}
