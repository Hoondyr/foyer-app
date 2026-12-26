import Foundation
import Testing
@testable import SSHCore

@Suite struct SnippetShortcutsTests {
    static let nas = UUID()
    static let pi = UUID()

    @Test func listedDropsTerminalSnippetsAndSortsByName() {
        let snippets = [
            Snippet(name: "uptime", command: "uptime"),
            Snippet(name: "Backup", command: "./backup.sh", run: .terminal),
            Snippet(name: "Disk", command: "df -h"),
        ]
        #expect(SnippetShortcuts.listed(snippets, outputOnly: true).map(\.name) == ["Disk", "uptime"])
        #expect(SnippetShortcuts.listed(snippets, outputOnly: false).map(\.name) == ["Backup", "Disk", "uptime"])
    }

    @Test func hostOnlySnippetIgnoresPickedHost() throws {
        let snippet = Snippet(name: "Disk", command: "df -h", host: Self.nas)
        #expect(try SnippetShortcuts.host(for: snippet, picked: Self.pi) == Self.nas)
        #expect(try SnippetShortcuts.host(for: snippet, picked: nil) == Self.nas)
    }

    @Test func everyHostSnippetUsesPickedHost() throws {
        let snippet = Snippet(name: "Disk", command: "df -h")
        #expect(try SnippetShortcuts.host(for: snippet, picked: Self.pi) == Self.pi)
    }

    @Test func everyHostSnippetNeedsHost() {
        let snippet = Snippet(name: "Disk", command: "df -h")
        #expect(throws: SnippetShortcutFailure.needsHost) { try SnippetShortcuts.host(for: snippet, picked: nil) }
    }

    @Test func tailKeepsLastNonEmptyLines() {
        let text = (1...15).map { "line \($0)" }.joined(separator: "\n") + "\n\n"
        #expect(SnippetShortcuts.tail(text) == (6...15).map { "line \($0)" }.joined(separator: "\n"))
        #expect(SnippetShortcuts.tail("a\n\nb\n", lines: 2) == "a\nb")
        #expect(SnippetShortcuts.tail("") == "")
    }

    @Test func failedCommandFailsUnlessContinue() throws {
        #expect(try SnippetShortcuts.outcome(text: "ok\n", exit: 0, continueOnFailure: false) == "ok\n")
        #expect(throws: SnippetShortcutFailure.exited(code: 2, tail: "no such file")) {
            try SnippetShortcuts.outcome(text: "no such file\n", exit: 2, continueOnFailure: false)
        }
        #expect(try SnippetShortcuts.outcome(text: "no such file\n", exit: 2, continueOnFailure: true) == "no such file\n")
    }

    @Test func failureMessages() {
        #expect(SnippetShortcutFailure.missingSnippet.message == "This snippet no longer exists.")
        #expect(SnippetShortcutFailure.missingHost.message == "That host is no longer in Foyer.")
        #expect(SnippetShortcutFailure.terminalSnippet.message == "This snippet opens in the Terminal. Use Open Snippet in Foyer.")
        #expect(SnippetShortcutFailure.needsHost.message == "Pick a host to run this snippet on.")
        #expect(SnippetShortcutFailure.connection("Can't reach nas: no answer").message == "Can't reach nas: no answer")
        #expect(SnippetShortcutFailure.exited(code: 1, tail: "").message == "Exited with code 1")
        #expect(SnippetShortcutFailure.exited(code: 1, tail: "oops").message == "Exited with code 1\n\noops")
        #expect(SnippetShortcutFailure.timedOut(tail: "still going").message == "Timed out after 10 minutes\n\nstill going")
        #expect(SnippetShortcutFailure.stopped(tail: "").message == "iOS stopped the snippet before it finished.")
    }

    @Test func progressLineCountsElapsedTime() {
        #expect(SnippetShortcuts.progressLine(host: "NAS", elapsed: .seconds(42), output: "") == "NAS · 0:42")
        #expect(SnippetShortcuts.progressLine(host: "NAS", elapsed: .seconds(125), output: "") == "NAS · 2:05")
        #expect(SnippetShortcuts.progressLine(host: "NAS", elapsed: .seconds(3725), output: "") == "NAS · 1:02:05")
    }

    @Test func progressLineShowsLatestLineCut() {
        #expect(SnippetShortcuts.progressLine(host: "NAS", elapsed: .seconds(3), output: "one\ntwo\n\n") == "NAS · 0:03 · two")
        let long = String(repeating: "x", count: 80)
        #expect(SnippetShortcuts.progressLine(host: "NAS", elapsed: .seconds(3), output: long)
            == "NAS · 0:03 · " + String(repeating: "x", count: 60) + "…")
    }

    @Test func addressesTryActiveThenMainThenFallback() throws {
        let main = try #require(URL(string: "ssh://me@192.168.50.10:22"))
        let away = try #require(URL(string: "ssh://me@nas.example.com:2222"))
        #expect(SnippetShortcuts.addresses(active: nil, main: main, fallback: away) == [main, away])
        #expect(SnippetShortcuts.addresses(active: away, main: main, fallback: away) == [away, main])
        #expect(SnippetShortcuts.addresses(active: main, main: main, fallback: nil) == [main])
    }

    @Test func lockedPhoneRunsOnlySnippetsThatAllowIt() throws {
        var snippet = Snippet(name: "Disk", command: "df -h")
        #expect(throws: SnippetShortcutFailure.locked) { try SnippetShortcuts.checkLock(snippet, isUnlocked: false) }
        #expect(throws: Never.self) { try SnippetShortcuts.checkLock(snippet, isUnlocked: true) }
        snippet.runsWhileLocked = true
        #expect(throws: Never.self) { try SnippetShortcuts.checkLock(snippet, isUnlocked: false) }
    }
}
