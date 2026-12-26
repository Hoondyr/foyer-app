import Foundation
import Testing
@testable import SSHCore

@Suite struct SnippetsTests {
    static let here = UUID()
    static let other = UUID()

    static func snippet(_ name: String, _ command: String = "uptime", group: String = "", host: UUID? = nil) -> Snippet {
        Snippet(name: name, command: command, group: group, host: host)
    }

    @Test func storeSavesReplacesRemoves() throws {
        let defaults = try #require(UserDefaults(suiteName: "snippets.\(UUID().uuidString)"))
        let store = SnippetStore(defaults: defaults)
        #expect(store.all().isEmpty)
        var disk = Self.snippet("Disk", "df -h")
        store.save(disk)
        store.save(Self.snippet("Uptime"))
        disk.run = .terminal
        disk.name = "Disk Space"
        store.save(disk)
        let saved = store.all()
        #expect(saved.count == 2)
        #expect(saved.first { $0.id == disk.id } == disk)
        store.remove(disk.id)
        #expect(store.all().map(\.name) == ["Uptime"])
        // A new store on the same defaults reads the same list.
        #expect(SnippetStore(defaults: defaults).all().map(\.name) == ["Uptime"])
    }

    @Test func newSnippetShowsOutputByDefault() {
        #expect(Self.snippet("A").run == .output)
    }

    @Test func sectionsFilterByHostAndGroup() {
        let snippets = [
            Self.snippet("zeta"),
            Self.snippet("Logs", group: "Docker"),
            Self.snippet("alpha"),
            Self.snippet("Mine", host: Self.here),
            Self.snippet("Theirs", host: Self.other),
            Self.snippet("Ps", group: "Docker", host: Self.here),
            Self.snippet("Apt", group: "apt"),
        ]
        let sections = Snippets.sections(snippets, host: Self.here, search: "")
        #expect(sections.map(\.title) == [nil, "apt", "Docker"])
        #expect(sections[0].snippets.map(\.name) == ["alpha", "Mine", "zeta"])
        #expect(sections[2].snippets.map(\.name) == ["Logs", "Ps"])
        #expect(!sections.flatMap(\.snippets).contains { $0.name == "Theirs" })
    }

    @Test func searchMatchesNameCommandGroup() {
        let snippets = [
            Self.snippet("Disk", "df -h"),
            Self.snippet("Restart", "docker restart web", group: "Web"),
            Self.snippet("Uptime"),
        ]
        #expect(Snippets.sections(snippets, host: Self.here, search: "DF").flatMap(\.snippets).map(\.name) == ["Disk"])
        #expect(Snippets.sections(snippets, host: Self.here, search: "docker").flatMap(\.snippets).map(\.name) == ["Restart"])
        #expect(Snippets.sections(snippets, host: Self.here, search: "web").flatMap(\.snippets).map(\.name) == ["Restart"])
        #expect(Snippets.sections(snippets, host: Self.here, search: "  ").flatMap(\.snippets).count == 3)
    }

    @Test func groupsMergeSpelling() {
        let snippets = [
            Self.snippet("A", group: "Docker"),
            Self.snippet("B", group: "docker "),
            Self.snippet("C", group: " "),
            Self.snippet("D", group: "Apt"),
        ]
        #expect(Snippets.groups(snippets) == ["Apt", "Docker"])
        let sections = Snippets.sections(snippets, host: Self.here, search: "")
        #expect(sections.map(\.title) == [nil, "Apt", "Docker"])
        #expect(sections[2].snippets.map(\.name) == ["A", "B"])
    }

    @Test func cleanStripsEscapes() {
        #expect(SnippetOutput.clean("\u{1B}[1;32mok\u{1B}[0m done\n") == "ok done\n")
        #expect(SnippetOutput.clean("\u{1B}]0;title\u{07}hi") == "hi")
        #expect(SnippetOutput.clean("\u{1B}]8;;http://x\u{1B}\\link\u{1B}]8;;\u{1B}\\") == "link")
        #expect(SnippetOutput.clean("a\u{1B}(Bb") == "ab")
        #expect(SnippetOutput.clean("tab\tkept\u{07}\u{08}") == "tab\tkept")
        #expect(SnippetOutput.clean("one\r\ntwo\r\n") == "one\ntwo\n")
    }

    @Test func carriageReturnRedrawsLine() {
        #expect(SnippetOutput.clean("10%\r50%\r100%\ndone") == "100%\ndone")
        // A redraw that is shorter keeps nothing of the older text.
        #expect(SnippetOutput.clean("loading...\rok\n") == "ok\n")
    }

    @Test func outputKeepsTail() {
        var output = SnippetOutput(limit: 10)
        output.append(Array("12345".utf8))
        #expect(output.text == "12345")
        #expect(!output.trimmed)
        output.append(Array("67890abc".utf8))
        #expect(output.text == "4567890abc")
        #expect(output.trimmed)
    }

    @Test func outputJoinsEscapesSplitAcrossChunks() {
        var output = SnippetOutput()
        output.append(Array("\u{1B}[3".utf8))
        output.append(Array("1mred\u{1B}[0m".utf8))
        #expect(output.text == "red")
    }

    @Test func cleanIsFastOnBigOutput() {
        // 256 KB of short lines with progress redraws: a follow-up redraw ten times a second
        // must not freeze the sheet.
        let line = String(repeating: "x", count: 40) + "\r" + String(repeating: "y", count: 8) + "\n"
        let raw = String(repeating: line, count: 256 * 1024 / line.utf8.count)
        let start = ContinuousClock.now
        let cleaned = SnippetOutput.clean(raw)
        #expect(ContinuousClock.now - start < .milliseconds(250))
        #expect(cleaned.hasPrefix("yyyyyyyy\nyyyyyyyy\n"))
    }

    @Test func trimmedOutputStartsOnAWholeLine() {
        var output = SnippetOutput(limit: 10)
        output.append(Array("abc\u{1B}[0mdef\nghi\n".utf8))
        #expect(output.trimmed)
        #expect(output.text == "ghi\n")
    }

    @Test func unreadableSnippetKeepsTheRestAndSurvivesSaving() throws {
        let defaults = try #require(UserDefaults(suiteName: "snippets.\(UUID().uuidString)"))
        let good = Self.snippet("Good")
        let entry = String(decoding: try JSONEncoder().encode(good), as: UTF8.self)
        defaults.set(Data("[{\"id\":\"odd\"},\(entry)]".utf8), forKey: SnippetStore.key)
        let store = SnippetStore(defaults: defaults)
        #expect(store.all() == [good])
        store.save(Self.snippet("New"))
        #expect(store.all().map(\.name) == ["Good", "New"])
        let raw = String(decoding: try #require(defaults.data(forKey: SnippetStore.key)), as: UTF8.self)
        #expect(raw.contains("\"odd\""))
    }

    /// Snippets saved before the switch existed stay readable, with it off.
    @Test func runsWhileLockedIsOffForSavedSnippets() throws {
        let saved = Data("""
        {"id":"\(UUID().uuidString)","name":"Disk","command":"df -h","group":"","run":"output"}
        """.utf8)
        let old = try JSONDecoder().decode(Snippet.self, from: saved)
        #expect(!old.runsWhileLocked)
        var on = old
        on.runsWhileLocked = true
        #expect(try JSONDecoder().decode(Snippet.self, from: JSONEncoder().encode(on)) == on)
    }
}
