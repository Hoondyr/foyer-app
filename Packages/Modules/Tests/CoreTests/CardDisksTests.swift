import Foundation
import Testing
@testable import Core

@Suite struct CardDisksTests {
    let server = UUID()

    func machine(_ key: String = "m1", disks: [DiskUsage]) -> MachineSummary {
        MachineSummary(id: MachineID(server: server, key: key), name: key, status: .up, disk: disks.first?.percent, disks: disks, kindID: "beszel", serverName: "Hub")
    }

    let root = DiskUsage(name: "Root", percent: 50)
    let pool = DiskUsage(name: "Pool", percent: 89)

    @Test func rootIsShownByDefault() {
        #expect(machine(disks: [root, pool]).cardDisks(chosen: []) == [root])
    }

    @Test func chosenDisksKeepTheMachinesOrder() {
        #expect(machine(disks: [root, pool]).cardDisks(chosen: ["Pool", "Root"]) == [root, pool])
        #expect(machine(disks: [root, pool]).cardDisks(chosen: ["Pool"]) == [pool])
    }

    @Test func aDiskThatIsGoneFallsBackToRoot() {
        #expect(machine(disks: [root, pool]).cardDisks(chosen: ["Old"]) == [root])
    }

    @Test func noDisksShowsNoBar() {
        #expect(machine(disks: []).cardDisks(chosen: ["Pool"]).isEmpty)
    }

    @Test func togglingAddsAndRemoves() {
        let nas = machine(disks: [root, pool])
        var choices = CardDiskChoices()
        choices.toggle("Pool", for: nas)
        #expect(nas.cardDisks(chosen: choices.chosen(for: nas.id)) == [root, pool])
        choices.toggle("Root", for: nas)
        #expect(nas.cardDisks(chosen: choices.chosen(for: nas.id)) == [pool])
    }

    @Test func theLastShownDiskStays() {
        let nas = machine(disks: [root, pool])
        var choices = CardDiskChoices()
        choices.toggle("Root", for: nas)
        #expect(nas.cardDisks(chosen: choices.chosen(for: nas.id)) == [root])
    }

    @Test func choicesArePerMachine() {
        let nas = machine("nas", disks: [root, pool])
        let pi = machine("pi", disks: [root, pool])
        var choices = CardDiskChoices()
        choices.toggle("Pool", for: nas)
        #expect(choices.chosen(for: pi.id).isEmpty)
        #expect(pi.cardDisks(chosen: choices.chosen(for: pi.id)) == [root])
    }

    @Test func choicesSurviveBeingSaved() throws {
        let nas = machine(disks: [root, pool])
        var choices = CardDiskChoices()
        choices.toggle("Pool", for: nas)
        let restored = try #require(CardDiskChoices(rawValue: choices.rawValue))
        #expect(restored == choices)
        #expect(restored.chosen(for: nas.id) == ["Root", "Pool"])
    }
}
