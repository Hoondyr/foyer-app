import Foundation

/// Select mode on a list: files, or library items keyed by server.
public struct ItemSelection<ID: Hashable & Sendable>: Hashable, Sendable {
    public var isSelecting: Bool
    public var ids: Set<ID>

    public init(isSelecting: Bool = false, ids: Set<ID> = []) {
        self.isSelecting = isSelecting
        self.ids = ids
    }

    public mutating func toggle(_ id: ID) {
        if ids.contains(id) { ids.remove(id) } else { ids.insert(id) }
    }

    public mutating func selectAll(_ all: [ID]) { ids = Set(all) }

    public mutating func end() {
        ids = []
        isSelecting = false
    }

    /// Drops ids for items that are gone after a reload.
    public mutating func prune(to existing: Set<ID>) { ids.formIntersection(existing) }
}

/// Select mode on a file list.
public typealias FileSelection = ItemSelection<Int>

/// The confirmation shown before files are deleted from disk. It names every file, up to 10.
public struct FileDeletePrompt: Hashable, Sendable, Identifiable {
    public let title: String
    public let message: String
    public let ids: [Int]
    public var id: [Int] { ids }

    static let listedLimit = 3

    public init?(files: [MediaFile]) {
        guard !files.isEmpty else { return nil }
        ids = files.map(\.id)
        title = files.count == 1 ? "Delete this file from disk?" : "Delete \(files.count) files from disk?"
        let names = files.prefix(Self.listedLimit).map(Self.name)
        if files.count == 1 {
            message = names[0]
        } else {
            let total = files.reduce(Int64(0)) { $0 + $1.size }
            var lines = ["\(files.count) files · \(total.formatted(.byteCount(style: .file)))"] + names
            if files.count > Self.listedLimit { lines.append("and \(files.count - Self.listedLimit) more") }
            message = lines.joined(separator: "\n")
        }
    }

    /// The file's name without its folders, so the confirmation stays short.
    static func name(_ file: MediaFile) -> String {
        guard let path = file.relativePath ?? file.path else { return "File \(file.id)" }
        return path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? path
    }
}
