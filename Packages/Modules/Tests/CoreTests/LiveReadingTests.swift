import Core
import Foundation
import Testing

@Suite struct LiveReadingTests {
    let hub = UUID()
    let host = UUID()

    func card(joined: [MachineSummary] = []) -> MachineSummary {
        MachineSummary(id: MachineID(server: hub, key: "nas"), name: "nas", status: .up, cpu: 7, memory: 43, temperature: 54,
                       kindID: "beszel", serverName: "Hub", joined: joined)
    }

    var ssh: MachineSummary {
        MachineSummary(id: MachineID(server: host, key: "ssh"), name: "nas", status: .up, kindID: "ssh", serverName: "nas", role: .ssh)
    }

    @Test func sshReadingReplacesBeszelNumbers() {
        let live = card(joined: [ssh]).applyingLive([ssh.id: LiveReading(cpu: 31, memory: 50, temperature: 66)])
        #expect(live.cpu == 31)
        #expect(live.memory == 50)
        #expect(live.temperature == 66)
    }

    @Test func noReadingKeepsBeszel() {
        let live = card(joined: [ssh]).applyingLive([:])
        #expect(live.cpu == 7)
        #expect(live.memory == 43)
        #expect(live.temperature == 54)
    }

    @Test func temperatureKeptWhenSSHHasNone() {
        let live = card(joined: [ssh]).applyingLive([ssh.id: LiveReading(cpu: nil, memory: 50, temperature: nil)])
        #expect(live.cpu == 7)
        #expect(live.memory == 50)
        #expect(live.temperature == 54)
    }

    @Test func sshOnlyCardGetsNumbers() {
        let live = ssh.applyingLive([ssh.id: LiveReading(cpu: 12, memory: 20, temperature: 40)])
        #expect(live.cpu == 12)
        #expect(live.memory == 20)
        #expect(live.temperature == 40)
    }
}
