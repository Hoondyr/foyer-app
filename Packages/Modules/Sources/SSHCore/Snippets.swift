import Core
import Foundation

/// How a snippet runs when tapped.
public enum SnippetRun: String, Codable, CaseIterable, Hashable, Sendable {
    case output, terminal

    public var title: String {
        switch self {
        case .output: "Show Output"
        case .terminal: "Terminal"
        }
    }
}

/// A saved command.
public struct Snippet: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var command: String
    public var group: String
    /// The one host it is for, or nil for every SSH host.
    public var host: UUID?
    public var run: SnippetRun
    /// Shortcuts and Siri may run it while the phone is locked.
    public var runsWhileLocked = false

    public init(id: UUID = UUID(), name: String, command: String, group: String = "", host: UUID? = nil, run: SnippetRun = .output) {
        self.id = id
        self.name = name
        self.command = command
        self.group = group
        self.host = host
        self.run = run
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        command = try c.decode(String.self, forKey: .command)
        group = try c.decode(String.self, forKey: .group)
        host = try c.decodeIfPresent(UUID.self, forKey: .host)
        run = try c.decode(SnippetRun.self, forKey: .run)
        // Missing in snippets saved before the setting existed.
        runsWhileLocked = try c.decodeIfPresent(Bool.self, forKey: .runsWhileLocked) ?? false
    }
}

/// The saved snippets, in UserDefaults (`ssh.snippets`).
public struct SnippetStore {
    static let key = "ssh.snippets"
    let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func all() -> [Snippet] {
        saved.items
    }

    /// Adds the snippet, or replaces the one with the same id where it stands.
    public func save(_ snippet: Snippet) {
        var list = all()
        if let index = list.firstIndex(where: { $0.id == snippet.id }) {
            list[index] = snippet
        } else {
            list.append(snippet)
        }
        write(list)
    }

    public func remove(_ id: UUID) {
        write(all().filter { $0.id != id })
    }

    private func write(_ list: [Snippet]) {
        var saved = saved
        saved.items = list
        try? saved.save(to: defaults, key: Self.key)
    }

    private var saved: SavedList<Snippet> { .load(from: defaults, key: Self.key) }
}

/// A group of snippets on the Snippets screen; `title` nil for the ungrouped ones.
public struct SnippetSection: Identifiable, Hashable, Sendable {
    public let title: String?
    public let snippets: [Snippet]
    public var id: String { title ?? "" }
}

public enum Snippets {
    /// The snippets shown on `host`'s screen: its own and every host's, matching `search`,
    /// ungrouped first, then each group A to Z, names A to Z inside.
    public static func sections(_ snippets: [Snippet], host: UUID, search: String) -> [SnippetSection] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let shown = snippets.filter { snippet in
            guard snippet.host == nil || snippet.host == host else { return false }
            guard !query.isEmpty else { return true }
            return [snippet.name, snippet.command, snippet.group].contains { $0.localizedCaseInsensitiveContains(query) }
        }
        let titles = groupTitles(snippets)
        var byGroup: [String: [Snippet]] = [:]
        for snippet in shown { byGroup[groupKey(snippet.group), default: []].append(snippet) }
        let byName: (Snippet, Snippet) -> Bool = { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        var sections: [SnippetSection] = []
        if let loose = byGroup[""] { sections.append(SnippetSection(title: nil, snippets: loose.sorted(by: byName))) }
        for title in sortedTitles(titles) {
            if let members = byGroup[groupKey(title)] {
                sections.append(SnippetSection(title: title, snippets: members.sorted(by: byName)))
            }
        }
        return sections
    }

    /// Every group name in use, each spelled as it was first written, A to Z.
    public static func groups(_ snippets: [Snippet]) -> [String] {
        sortedTitles(groupTitles(snippets))
    }

    private static func groupKey(_ group: String) -> String {
        group.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// The first spelling of each group, keyed by its folded name.
    private static func groupTitles(_ snippets: [Snippet]) -> [String: String] {
        var titles: [String: String] = [:]
        for snippet in snippets {
            let key = groupKey(snippet.group)
            if !key.isEmpty, titles[key] == nil {
                titles[key] = snippet.group.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return titles
    }

    private static func sortedTitles(_ titles: [String: String]) -> [String] {
        titles.values.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }
}

/// A command's output as it arrives: the last `limit` bytes, cleaned for showing.
public struct SnippetOutput: Sendable {
    public let limit: Int
    public private(set) var trimmed = false
    private var bytes: [UInt8] = []

    public init(limit: Int = 256 * 1024) {
        self.limit = limit
    }

    public mutating func append(_ chunk: [UInt8]) {
        bytes.append(contentsOf: chunk)
        if bytes.count > limit {
            bytes.removeFirst(bytes.count - limit)
            // Start on a whole line, so no half character or half escape shows at the top.
            if let newline = bytes.firstIndex(of: 10) { bytes.removeSubrange(...newline) }
            trimmed = true
        }
    }

    /// The whole kept output, cleaned (an escape split between chunks is whole again here).
    public var text: String { Self.clean(String(decoding: bytes, as: UTF8.self)) }

    /// Output as a plain text view shows it: terminal escapes removed, `\r\n` as `\n`, a lone
    /// `\r` starting its line over (a progress bar keeps its last state), other control
    /// characters except tab dropped.
    public static func clean(_ raw: String) -> String {
        let scalars = Array(raw.unicodeScalars)
        var out: [Unicode.Scalar] = []
        out.reserveCapacity(scalars.count)
        var lineStart = 0
        var index = 0
        func at(_ offset: Int) -> UInt32? { index + offset < scalars.count ? scalars[index + offset].value : nil }
        while index < scalars.count {
            let value = scalars[index].value
            switch value {
            case 0x1B:
                index += escapeLength(scalars, from: index)
                continue
            case 0x0A:
                out.append(scalars[index])
                lineStart = out.count
            case 0x09:
                out.append(scalars[index])
            case 0x0D:
                // `\r\n` is a newline; a `\r` at the very end waits for what follows.
                if let next = at(1), next != 0x0A {
                    out.removeSubrange(lineStart...)
                }
            case 0..<0x20, 0x7F:
                break
            default:
                out.append(scalars[index])
            }
            index += 1
        }
        var text = String.UnicodeScalarView()
        text.append(contentsOf: out)
        return String(text)
    }

    /// How many scalars the escape starting at `start` (an ESC) takes, the ESC included.
    private static func escapeLength(_ scalars: [Unicode.Scalar], from start: Int) -> Int {
        var index = start + 1
        guard index < scalars.count else { return 1 }
        switch scalars[index].value {
        case 0x5B: // CSI: parameters, then one final byte 0x40...0x7E
            index += 1
            while index < scalars.count, !(0x40...0x7E).contains(scalars[index].value) { index += 1 }
            return min(index + 1, scalars.count) - start
        case 0x5D, 0x50, 0x58, 0x5E, 0x5F: // OSC, DCS, SOS, PM, APC: up to BEL or ESC \
            index += 1
            while index < scalars.count {
                if scalars[index].value == 0x07 { return index + 1 - start }
                if scalars[index].value == 0x1B, index + 1 < scalars.count, scalars[index + 1].value == 0x5C {
                    return index + 2 - start
                }
                index += 1
            }
            return scalars.count - start
        default: // intermediate bytes 0x20...0x2F, then one final byte
            while index < scalars.count, (0x20...0x2F).contains(scalars[index].value) { index += 1 }
            return min(index + 1, scalars.count) - start
        }
    }
}
