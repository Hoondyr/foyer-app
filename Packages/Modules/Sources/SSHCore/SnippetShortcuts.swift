import Foundation

/// Why a snippet run from Shortcuts didn't hand back its output.
public enum SnippetShortcutFailure: Error, Equatable, Sendable {
    case missingSnippet, missingHost, terminalSnippet, needsHost
    /// The phone is locked and the snippet doesn't allow that.
    case locked
    /// Couldn't connect; the text says why (from the SSH client's messages).
    case connection(String)
    case exited(code: Int, tail: String)
    case timedOut(tail: String)
    /// iOS ended the run (the extended background time ran out, or it was cancelled).
    case stopped(tail: String)

    public var message: String {
        switch self {
        case .missingSnippet: "This snippet no longer exists."
        case .missingHost: "That host is no longer in Foyer."
        case .terminalSnippet: "This snippet opens in the Terminal. Use Open Snippet in Foyer."
        case .needsHost: "Pick a host to run this snippet on."
        case .locked: "Unlock your iPhone to run this snippet, or turn on Run While Locked for it in Foyer."
        case let .connection(text): text
        case let .exited(code, tail): Self.with("Exited with code \(code)", tail)
        case let .timedOut(tail): Self.with("Timed out after 10 minutes", tail)
        case let .stopped(tail): Self.with("iOS stopped the snippet before it finished.", tail)
        }
    }

    private static func with(_ head: String, _ tail: String) -> String {
        tail.isEmpty ? head : "\(head)\n\n\(tail)"
    }
}

/// The rules behind the Run Snippet and Open Snippet in Foyer actions.
public enum SnippetShortcuts {
    /// The longest a run from Shortcuts may take (the design's 10-minute cap).
    public static let timeLimit: Duration = .seconds(600)

    /// The snippets a Shortcuts picker lists: Run Snippet leaves out Terminal ones. Names A to Z.
    public static func listed(_ snippets: [Snippet], outputOnly: Bool) -> [Snippet] {
        snippets
            .filter { !outputOnly || $0.run == .output }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Shortcuts can run an action on a locked phone, so each snippet has to allow it.
    public static func checkLock(_ snippet: Snippet, isUnlocked: Bool) throws(SnippetShortcutFailure) {
        guard isUnlocked || snippet.runsWhileLocked else { throw .locked }
    }

    /// The host a run goes to: a host-only snippet's own host whatever was picked, else the
    /// picked one; with neither, the action has to ask.
    public static func host(for snippet: Snippet, picked: UUID?) throws(SnippetShortcutFailure) -> UUID {
        if let own = snippet.host { return own }
        guard let picked else { throw .needsHost }
        return picked
    }

    /// The last `lines` non-empty lines, for a failure message.
    public static func tail(_ text: String, lines: Int = 10) -> String {
        let kept = text.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return kept.suffix(lines).joined(separator: "\n")
    }

    /// The output, or a failure when the command exited non-zero and the shortcut shouldn't
    /// carry on.
    public static func outcome(text: String, exit: Int, continueOnFailure: Bool) throws(SnippetShortcutFailure) -> String {
        if exit == 0 || continueOnFailure { return text }
        throw .exited(code: exit, tail: tail(text))
    }

    /// The Live Activity's subtitle: host, elapsed time, and the latest output line. The time
    /// changes every second, so a quiet command still reports progress.
    public static func progressLine(host: String, elapsed: Duration, output: String) -> String {
        let seconds = max(0, Int(elapsed.components.seconds))
        let clock = seconds >= 3600
            ? String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
            : String(format: "%d:%02d", seconds / 60, seconds % 60)
        var line = "\(host) · \(clock)"
        if let last = tail(output, lines: 1).nilIfEmpty {
            line += " · " + (last.count > 60 ? String(last.prefix(60)) + "…" : last)
        }
        return line
    }

    /// Where to connect, in order: the address the app is using now, the main one, the fallback.
    public static func addresses(active: URL?, main: URL, fallback: URL?) -> [URL] {
        var list: [URL] = []
        for url in [active, main, fallback].compactMap({ $0 }) where !list.contains(url) {
            list.append(url)
        }
        return list
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
