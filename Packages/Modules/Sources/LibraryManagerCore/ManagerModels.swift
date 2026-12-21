import Core
import Foundation

// Models shared by Sonarr and Radarr (both speak the same v3 API dialect).

public struct QualityProfile: Codable, Identifiable, Hashable, Sendable {
    public let id: Int
    public let name: String

    public init(id: Int, name: String) {
        self.id = id
        self.name = name
    }
}

public struct RootFolder: Codable, Identifiable, Hashable, Sendable {
    public let id: Int
    public let path: String
    public let freeSpace: Int64?
    public let accessible: Bool?

    public init(id: Int, path: String, freeSpace: Int64?, accessible: Bool?) {
        self.id = id
        self.path = path
        self.freeSpace = freeSpace
        self.accessible = accessible
    }
}

public struct SystemStatus: Codable, Sendable {
    public let version: String
    public let appName: String?
}

public enum CoverType: String, LenientEnum, Codable {
    case poster, fanart, banner, cover, disc, logo, unknown
}

public struct MediaImage: Codable, Hashable, Sendable {
    public let coverType: CoverType
    public let url: String?
    public let remoteUrl: URL?

    public init(coverType: CoverType, url: String?, remoteUrl: URL?) {
        self.coverType = coverType
        self.url = url
        self.remoteUrl = remoteUrl
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        coverType = try container.decodeIfPresent(CoverType.self, forKey: .coverType) ?? .unknown
        url = try container.decodeIfPresent(String.self, forKey: .url)
        // A malformed remote URL should not fail the whole item.
        let remote: String? = try? container.decodeIfPresent(String.self, forKey: .remoteUrl)
        remoteUrl = remote.flatMap(URL.init(string:))
    }
}

public struct QueuePage<Record: Decodable & Sendable>: Decodable, Sendable {
    public let page: Int
    public let pageSize: Int
    public let totalRecords: Int
    public let records: [Record]
}

/// "Messages" attached to a queue item (import problems and the like).
public struct QueueStatusMessage: Decodable, Hashable, Sendable {
    public let title: String?
    public let messages: [String]

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        title = try container.decodeIfPresent(String.self, forKey: .title)
        messages = try container.decodeIfPresent([String].self, forKey: .messages) ?? []
    }

    private enum CodingKeys: String, CodingKey { case title, messages }
}

/// A file's quality as the servers nest it: `{"quality": {"quality": {"name": …}}}`.
struct NestedQuality: Decodable {
    struct Inner: Decodable { let name: String? }
    let quality: Inner?
}

extension KeyedDecodingContainer {
    /// Decodes `[T]`, treating a missing key or `null` as empty.
    public func decodeArray<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> [T] {
        try decodeIfPresent([T].self, forKey: key) ?? []
    }

    /// Reads `quality.quality.name`, or "Unknown".
    public func decodeQualityName(forKey key: Key) -> String {
        let nested: NestedQuality? = try? decodeIfPresent(NestedQuality.self, forKey: key)
        return nested?.quality?.name ?? "Unknown"
    }
}

extension QualityProfile {
    /// The name the detail header's chip shows for a series' or movie's profile id.
    public static func name(of id: Int, in profiles: [QualityProfile]) -> String? {
        profiles.first { $0.id == id }?.name
    }
}
