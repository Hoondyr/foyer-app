import Core
import Foundation
import Testing
@testable import TracearrCore

@Suite struct TracearrMachinesTests {
    let instance = ServiceInstance(kindID: "tracearr", name: "Tracearr", baseURL: URL(string: "http://nas.local:3000/")!)

    func server(_ name: String, _ status: TracearrMediaServer.Status, historical: Bool = false, streams: Int = 0) -> TracearrMediaServer {
        TracearrMediaServer(id: name, name: name, status: status, historical: historical, activeStreams: streams)
    }

    @Test func oneMediaMachineWithTheHost() async throws {
        let fake = FakeTracearr()
        fake.serversValue = TracearrServers(servers: [server("Jellyfin", .up, streams: 2)], tracearrVersion: "3.3.3")
        let machines = try await TracearrMachines(instance: instance, client: fake).machines()
        #expect(machines.count == 1)
        let machine = try #require(machines.first)
        #expect(machine.role == .media)
        #expect(machine.host == "nas.local")
        #expect(machine.status == .up)
        #expect(machine.id == MachineID(server: instance.id, key: "media"))
        #expect(machine.pick == .automatic)
        #expect(machine.activeStreams == 2)
    }

    @Test func machineDownWhenMediaServerDown() async throws {
        let fake = FakeTracearr()
        fake.serversValue = TracearrServers(servers: [server("Jellyfin", .down), server("Old", .down, historical: true)], tracearrVersion: "3.3.3")
        #expect(try await TracearrMachines(instance: instance, client: fake).machines().first?.status == .down)
        fake.serversValue = TracearrServers(servers: [server("Jellyfin", .up), server("Old", .down, historical: true)], tracearrVersion: "3.3.3")
        #expect(try await TracearrMachines(instance: instance, client: fake).machines().first?.status == .up)
    }

    @Test func machineDownWhenTracearrFails() async throws {
        let fake = FakeTracearr()
        fake.failure = .timedOut
        let machine = try await TracearrMachines(instance: instance, client: fake).machines().first
        #expect(machine?.status == .down)
        #expect(machine?.activeStreams == nil)
    }

    @Test func machineUsesSavedPick() async throws {
        var picked = instance
        picked.machine = ""
        #expect(try await TracearrMachines(instance: picked, client: FakeTracearr()).machines().first?.pick == MachinePick.none)
    }
}
