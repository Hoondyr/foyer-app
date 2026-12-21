import Foundation

/// A series or movie path as a root folder plus a folder name, using the server's own separator.
public struct FolderPath: Equatable, Sendable {
    public var root: String
    public var folder: String

    public init(root: String, folder: String) {
        self.root = root
        self.folder = folder
    }

    /// Picks the longest root folder the path sits under, or the path's parent when none fits.
    public static func split(_ path: String, roots: [String]) -> FolderPath {
        let match = roots
            .map { trimmed($0) }
            .filter { !$0.isEmpty && path.count > $0.count && path.hasPrefix($0) && isSeparator(path[path.index(path.startIndex, offsetBy: $0.count)]) }
            .max { $0.count < $1.count }
        if let match {
            let rest = path.dropFirst(match.count + 1)
            return FolderPath(root: match, folder: String(rest))
        }
        guard let cut = path.lastIndex(where: isSeparator) else { return FolderPath(root: "", folder: path) }
        return FolderPath(root: String(path[..<cut]), folder: String(path[path.index(after: cut)...]))
    }

    /// Root and folder joined once with the root's separator: `\` for a Windows root, `/` otherwise.
    public var joined: String {
        let base = Self.trimmed(root)
        let separator = Self.isWindows(base) ? "\\" : "/"
        let name = folder.trimmingCharacters(in: CharacterSet(charactersIn: "/\\"))
        return base + separator + name
    }

    /// Whether the folder name is filled in, so the path names a folder of its own.
    public var isComplete: Bool { !folder.trimmingCharacters(in: .whitespaces).isEmpty }

    /// A Windows root: it uses backslashes, or it's a bare drive such as `D:`.
    private static func isWindows(_ root: String) -> Bool {
        if root.contains("\\") && !root.contains("/") { return true }
        return root.wholeMatch(of: /[A-Za-z]:/) != nil
    }

    private static func isSeparator(_ character: Character) -> Bool { character == "/" || character == "\\" }

    /// A root folder as `split` reports it: without trailing separators.
    public static func normalizedRoot(_ root: String) -> String { trimmed(root) }

    /// Drops trailing separators, but keeps a bare "/" root as "".
    private static func trimmed(_ root: String) -> String {
        var root = root
        while let last = root.last, isSeparator(last) { root.removeLast() }
        return root
    }
}
