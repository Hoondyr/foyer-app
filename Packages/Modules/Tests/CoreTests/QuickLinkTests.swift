import Foundation
import Testing
@testable import Core

@Suite struct QuickLinkTests {
    private func link(_ name: String, _ url: String = "https://a.org") -> QuickLink {
        QuickLink(name: name, url: URL(string: url)!)
    }

    @Test func addressAddsScheme() {
        #expect(QuickLink.address(from: " seedpool.org ")?.absoluteString == "https://seedpool.org")
    }

    @Test func addressKeepsHTTP() {
        #expect(QuickLink.address(from: "http://10.0.0.2:9696")?.absoluteString == "http://10.0.0.2:9696")
    }

    @Test func addressRefusesNoHost() {
        #expect(QuickLink.address(from: "https://") == nil)
        #expect(QuickLink.address(from: "") == nil)
        #expect(QuickLink.address(from: "   ") == nil)
        #expect(QuickLink.address(from: "ftp://x.org") == nil)
        #expect(QuickLink.address(from: "seed pool.org") == nil)
    }

    @Test func moveBefore() {
        let a = link("a"), b = link("b"), c = link("c")
        var list = QuickLinkList()
        list.add(a); list.add(b); list.add(c)
        list.move(id: c.id, before: a.id)
        #expect(list.links.map(\.name) == ["c", "a", "b"])
        list.move(id: c.id, before: nil)
        #expect(list.links.map(\.name) == ["a", "b", "c"])
        list.move(id: a.id, before: a.id)
        #expect(list.links.map(\.name) == ["a", "b", "c"])
    }

    @Test func moveOntoLaterTileTakesItsPlace() {
        let a = link("a"), b = link("b"), c = link("c")
        var list = QuickLinkList()
        list.add(a); list.add(b); list.add(c)
        list.move(id: a.id, before: b.id)
        #expect(list.links.map(\.name) == ["b", "a", "c"])
        list.move(id: a.id, before: c.id)
        #expect(list.links.map(\.name) == ["b", "c", "a"])
        list.move(id: a.id, before: b.id)
        #expect(list.links.map(\.name) == ["a", "b", "c"])
    }

    @Test func updateAndRemove() {
        var a = link("a")
        let b = link("b")
        var list = QuickLinkList()
        list.add(a); list.add(b)
        a.name = "renamed"
        list.update(a)
        #expect(list.links.map(\.name) == ["renamed", "b"])
        list.remove(id: b.id)
        #expect(list.links.map(\.name) == ["renamed"])
    }

    @Test func roundTripsDefaults() throws {
        let suite = "quicklinks-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(QuickLinkList.load(from: defaults).links.isEmpty)
        var list = QuickLinkList()
        list.add(link("a")); list.add(link("b", "http://10.0.0.2:9696"))
        list.save(to: defaults)
        #expect(QuickLinkList.load(from: defaults) == list)
    }

    @Test func displayNameFallsBackToHost() {
        #expect(link(" ", "https://www.torrentleech.org/path").displayName == "torrentleech.org")
        #expect(link("Seedpool").displayName == "Seedpool")
    }

    @Test func initialAndColour() {
        let one = link("seedpool"), two = link("seedpool")
        #expect(one.initial == "S")
        #expect(one.colorIndex == two.colorIndex)
        #expect((0..<8).contains(one.colorIndex))
    }

    @Test func unreadableLinkKeepsTheRestAndSurvivesSaving() throws {
        let defaults = try #require(UserDefaults(suiteName: "links.\(UUID().uuidString)"))
        let good = QuickLink(name: "Good", url: URL(string: "https://good.test")!)
        let entry = String(decoding: try JSONEncoder().encode(good), as: UTF8.self)
        defaults.set(Data("{\"links\":[{\"id\":\"odd\"},\(entry)]}".utf8), forKey: QuickLinkList.defaultsKey)
        var list = QuickLinkList.load(from: defaults)
        #expect(list.links == [good])
        list.add(QuickLink(name: "New", url: URL(string: "https://new.test")!))
        list.save(to: defaults)
        #expect(QuickLinkList.load(from: defaults).links.map(\.name) == ["Good", "New"])
        let raw = String(decoding: try #require(defaults.data(forKey: QuickLinkList.defaultsKey)), as: UTF8.self)
        #expect(raw.contains("\"odd\""))
    }
}
