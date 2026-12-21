import Foundation

/// What the Terminal tile's picker lists.
public enum TerminalPicker {
    /// The plain terminals open for one place, in order: "Terminal 1", "Terminal 2" …
    public static func terminals(in list: [SessionInfo], key: String) -> [(id: UUID, title: String)] {
        list.filter { $0.key == key }.enumerated().map { index, info in (info.id, "Terminal \(index + 1)") }
    }

    /// The picker shows only when there is something to choose between.
    public static func isNeeded(openTerminals: Int, tmuxSessions: Int) -> Bool {
        openTerminals > 0 || tmuxSessions > 0
    }
}
