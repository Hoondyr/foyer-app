import Foundation

/// Where journal lines come from.
public enum JournalSource: Hashable, Sendable {
    case system, auth, kernel
    case unit(String, user: Bool)

    public static let logs: [JournalSource] = [.system, .auth, .kernel]

    public var title: String {
        switch self {
        case .system: "System"
        case .auth: "SSH and Auth"
        case .kernel: "Kernel"
        case let .unit(name, _): name
        }
    }

    var arguments: String {
        switch self {
        case .system: ""
        // auth and authpriv: sshd, sudo, su, logins.
        case .auth: " SYSLOG_FACILITY=4 SYSLOG_FACILITY=10"
        case .kernel: " -k"
        case let .unit(name, user): (user ? " --user-unit " : " -u ") + InstallCommand.quoted(name)
        }
    }
}

public enum JournalLevel: String, CaseIterable, Sendable {
    case all, warnings, errors

    public var title: String {
        switch self {
        case .all: "All"
        case .warnings: "Warnings and Up"
        case .errors: "Errors"
        }
    }

    /// The highest (least severe) syslog priority shown.
    public var maxPriority: Int? {
        switch self {
        case .all: nil
        case .warnings: 4
        case .errors: 3
        }
    }
}

public enum JournalRange: String, CaseIterable, Sendable {
    case recent, hour, today, boot

    public var title: String {
        switch self {
        case .recent: "Latest"
        case .hour: "Last Hour"
        case .today: "Today"
        case .boot: "This Boot"
        }
    }

    var arguments: String {
        switch self {
        case .recent: ""
        case .hour: " --since=-1h"
        case .today: " --since=today"
        case .boot: " -b"
        }
    }
}

public struct JournalEntry: Identifiable, Hashable, Sendable {
    public let cursor: String
    public let date: Date
    /// Syslog priority: 0 emergency … 3 error, 4 warning … 7 debug.
    public let priority: Int
    public let identifier: String
    public let pid: Int?
    public let message: String
    public var id: String { cursor }

    public var isError: Bool { priority <= 3 }
    public var isWarning: Bool { priority == 4 }
}

public struct JournalRead: Hashable, Sendable {
    public let entries: [JournalEntry]
    /// No journalctl on the server.
    public let unavailable: Bool
    /// Read with `sudo -n` (every log); following uses the same.
    public var usedSudo = false
    /// journalctl said this user sees only part of the journal.
    public var limited = false
}

public enum Journal {
    /// The latest lines as JSON. Not root: `sudo -n` when the server allows it without a password
    /// (every log; `@@sudo` says so), else the user's own view, keeping journalctl's hint about it.
    public static func command(source: JournalSource, range: JournalRange, limit: Int = 500, asRoot: Bool) -> String {
        let call = "journalctl -o json --no-pager" + source.arguments + " -n \(limit)" + range.arguments
        let read: String
        if asRoot {
            read = call
        } else if case .unit(_, user: true) = source {
            // A user unit's journal is the user's own; sudo would read root's.
            read = call + " 2>&1"
        } else {
            read = "if sudo -n true 2>/dev/null; then echo @@sudo; sudo -n \(call); else \(call) 2>&1; fi"
        }
        return "command -v journalctl >/dev/null 2>&1 || echo @@none; " + read + "; true"
    }

    /// New lines as they come (`-f`), after the last one read, or from now when there was none.
    /// One stream for as long as Follow is on, so sudo is asked once, not on every line.
    public static func followCommand(source: JournalSource, after cursor: String?, sudo: Bool) -> String {
        var call = "journalctl -f -o json --no-pager" + source.arguments
        call += cursor.map { " --after-cursor=" + InstallCommand.quoted($0) } ?? " -n 0"
        return sudo ? "sudo -n " + call : call + " 2>/dev/null"
    }

    static let limitedHints = ["not seeing messages from other users", "insufficient permissions", "no journal files were opened"]

    public static func parse(_ output: String) -> JournalRead {
        var entries: [JournalEntry] = []
        var seen = Set<String>()
        var read = JournalRead(entries: [], unavailable: false)
        var unavailable = false
        // Only "\n" ends a line: a message may hold U+2028, which journalctl writes as is.
        for line in output.split(separator: "\n", omittingEmptySubsequences: true) {
            if line == "@@none" {
                unavailable = true
                continue
            }
            if line == "@@sudo" {
                read.usedSudo = true
                continue
            }
            guard line.first == "{" else {
                let lower = line.lowercased()
                if limitedHints.contains(where: { lower.contains($0) }) { read.limited = true }
                continue
            }
            guard let entry = entry(String(line)), seen.insert(entry.cursor).inserted else { continue }
            entries.append(entry)
        }
        var result = JournalRead(entries: entries, unavailable: unavailable)
        result.usedSudo = read.usedSudo
        result.limited = read.limited
        return result
    }

    /// One JSON line, or nil when it isn't one.
    public static func entry(_ line: String) -> JournalEntry? {
        guard let data = line.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let cursor = object["__CURSOR"] as? String else { return nil }
        let micros = (object["__REALTIME_TIMESTAMP"] as? String).flatMap(Double.init) ?? 0
        let priority = first(object["PRIORITY"]).flatMap(Int.init) ?? 6
        let identifier = first(object["SYSLOG_IDENTIFIER"]) ?? first(object["_COMM"])
            ?? (first(object["_TRANSPORT"]) == "kernel" ? "kernel" : "")
        let pid = (first(object["_PID"]) ?? first(object["SYSLOG_PID"])).flatMap(Int.init)
        return JournalEntry(cursor: cursor, date: Date(timeIntervalSince1970: micros / 1_000_000), priority: priority,
                            identifier: identifier, pid: pid, message: message(object["MESSAGE"]))
    }

    /// A field's text: journalctl gives an array when a field repeats.
    static func first(_ value: Any?) -> String? {
        if let text = value as? String { return text }
        if let texts = value as? [Any] { return texts.first.flatMap { $0 as? String } }
        return nil
    }

    /// A string, or bytes when the line wasn't valid UTF-8 (journalctl then prints an array).
    static func message(_ value: Any?) -> String {
        if let text = value as? String { return text }
        if value is NSNull { return "(message too long to show)" }
        if let numbers = value as? [NSNumber], !numbers.isEmpty, !(value is [String]) {
            return String(decoding: numbers.map { UInt8(truncatingIfNeeded: $0.intValue) }, as: UTF8.self)
        }
        if let values = value as? [Any], let firstValue = values.first {
            return message(firstValue)
        }
        return ""
    }

    public static func counts(_ entries: [JournalEntry]) -> (warnings: Int, errors: Int) {
        (entries.filter { $0.priority <= 4 }.count, entries.filter(\.isError).count)
    }

    public static func filtered(_ entries: [JournalEntry], level: JournalLevel, search: String) -> [JournalEntry] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        return entries.filter { entry in
            if let max = level.maxPriority, entry.priority > max { return false }
            return query.isEmpty || entry.message.lowercased().contains(query) || entry.identifier.lowercased().contains(query)
        }
    }
}
