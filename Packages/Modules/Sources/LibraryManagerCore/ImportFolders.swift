import Foundation

/// Where manual import reads files from: a download in the queue, or a folder on the server.
public enum ImportSource: Hashable, Sendable {
    case download(String)
    case folder(String)
}

/// One folder on the server.
public struct ServerFolder: Decodable, Hashable, Sendable {
    public let name: String
    public let path: String

    public init(name: String, path: String) {
        self.name = name
        self.path = path
    }
}

/// The folders inside one path, from `api/v3/filesystem`.
public struct FolderListing: Decodable, Sendable {
    public let parent: String?
    public let folders: [ServerFolder]

    public init(parent: String?, folders: [ServerFolder]) {
        self.parent = parent
        self.folders = folders
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let parent = try container.decodeIfPresent(String.self, forKey: .parent)
        self.parent = parent?.isEmpty == true ? nil : parent
        folders = try container.decodeArray(ServerFolder.self, forKey: .directories)
    }

    private enum CodingKeys: String, CodingKey { case parent, directories }
}

/// Favourite and recently used import folders, kept on the phone for each server
/// (the web UI keeps them in the browser).
public struct ImportFolders: Codable, Hashable, Sendable {
    public struct RecentFolder: Codable, Hashable, Sendable {
        public var path: String
        public var lastUsed: Date
    }

    public static let recentLimit = 10

    public private(set) var recent: [RecentFolder] = []
    public private(set) var favorites: [String] = []

    public init() {}

    /// "/data/x/" and "/data/x" (or `D:\x\` and `D:\x`) are the same folder.
    static func key(_ path: String) -> String {
        var key = path.trimmingCharacters(in: .whitespaces)
        while key.count > 1, let last = key.last, last == "/" || last == "\\" { key.removeLast() }
        return key
    }

    public mutating func used(_ path: String, at date: Date) {
        let key = Self.key(path)
        recent.removeAll { Self.key($0.path) == key }
        recent.insert(RecentFolder(path: path, lastUsed: date), at: 0)
        if recent.count > Self.recentLimit { recent.removeLast(recent.count - Self.recentLimit) }
    }

    public mutating func removeRecent(_ path: String) {
        let key = Self.key(path)
        recent.removeAll { Self.key($0.path) == key }
    }

    public mutating func toggleFavorite(_ path: String) {
        let key = Self.key(path)
        if favorites.contains(where: { Self.key($0) == key }) {
            favorites.removeAll { Self.key($0) == key }
        } else {
            favorites.append(path)
        }
    }

    /// Whether the folder is in Recent, however its trailing slash is typed.
    public func isRecent(_ path: String) -> Bool {
        let key = Self.key(path)
        return recent.contains { Self.key($0.path) == key }
    }

    public func isFavorite(_ path: String) -> Bool {
        let key = Self.key(path)
        return favorites.contains { Self.key($0) == key }
    }
}
