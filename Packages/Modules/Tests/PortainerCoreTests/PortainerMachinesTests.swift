import Core
import Foundation
import Testing
@testable import PortainerCore

@Suite struct PortainerMachinesTests {
    let server = ServerTag(id: UUID(), name: "Portainer")

    @Test func environmentsBecomeDockerMachines() async throws {
        let fake = FakePortainer()
        await fake.set(environments: [PortainerEnvironment(id: 1, name: "local", url: "unix:///var/run/docker.sock")])
        await fake.set(containers: [
            DockerContainer(id: "a", name: "a", state: .running, status: "Up 3 days (healthy)"),
            DockerContainer(id: "b", name: "b", state: .running, status: "Up 3 days (unhealthy)"),
            DockerContainer(id: "c", name: "c", state: .exited, status: "Exited (1) 2 hours ago"),
            DockerContainer(id: "d", name: "d", state: .exited, status: "Exited (0) 3 days ago"),
        ], env: 1)
        await fake.set(dockerName: "mediaserver", env: 1)
        let machines = try await PortainerMachines(server: server, client: fake).machines()
        let local = try #require(machines.first)
        #expect(local.id == MachineID(server: server.id, key: "1"))
        #expect(local.role == .docker)
        #expect(local.kindID == "portainer")
        #expect(local.dockerName == "mediaserver")
        #expect(local.host == nil)
        #expect(local.docker == DockerSummary(running: 2, stopped: 2, unhealthy: 1, failed: 1))
        #expect(local.docker?.isTroubled == true)
    }

    @Test func stacksAreCountedFromContainers() {
        let summary = PortainerMachines.summary([
            DockerContainer(id: "a", name: "a", state: .running, stack: "media"),
            DockerContainer(id: "b", name: "b", state: .exited, stack: "media"),
            DockerContainer(id: "c", name: "c", state: .exited, stack: "backup"),
            DockerContainer(id: "d", name: "d", state: .running),
        ])
        #expect(summary.stacks == 2)
        #expect(summary.runningStacks == 1)
    }

    /// Stopping a stack in Portainer removes its containers, so stopped stacks only show up
    /// in Portainer's stack list.
    @Test func stoppedStacksComeFromPortainer() async throws {
        let fake = FakePortainer()
        await fake.set(environments: [PortainerEnvironment(id: 1, name: "local", url: "unix:///var/run/docker.sock")])
        await fake.set(containers: [
            DockerContainer(id: "a", name: "a", state: .running, stack: "media"),
            DockerContainer(id: "b", name: "b", state: .running, stack: "outside"),
        ], env: 1)
        await fake.set(stacks: [
            PortainerStack(id: 1, name: "media", endpointID: 1),
            PortainerStack(id: 2, name: "backup", endpointID: 1, status: .inactive),
            PortainerStack(id: 3, name: "old", endpointID: 1, status: .inactive),
        ], env: 1)
        await fake.set(imagesDiskUsage: 12_400_000_000, env: 1)
        let local = try #require(try await PortainerMachines(server: server, client: fake).machines().first)
        #expect(local.docker?.imagesBytes == 12_400_000_000)
        #expect(local.docker?.stacks == 4)
        #expect(local.docker?.runningStacks == 2)
    }

    @Test func downEnvironmentHasNoCounts() async throws {
        let fake = FakePortainer()
        await fake.set(environments: [PortainerEnvironment(id: 3, name: "pi", url: "tcp://192.168.50.50:9001", status: .down)])
        let pi = try #require(try await PortainerMachines(server: server, client: fake).machines().first)
        #expect(pi.status == .down)
        #expect(pi.docker == nil)
        #expect(pi.host == "192.168.50.50")
        #expect(await fake.count("containers") == 0)
    }

    @Test func oneEnvironmentFailingStillListsOthers() async throws {
        let fake = FakePortainer()
        await fake.set(environments: [PortainerEnvironment(id: 1, name: "a"), PortainerEnvironment(id: 2, name: "b")])
        await fake.set(containers: [DockerContainer(id: "x", name: "x", state: .running)], env: 1)
        await fake.fail(env: 2)
        let machines = try await PortainerMachines(server: server, client: fake).machines()
        #expect(machines.map(\.name) == ["a", "b"])
        #expect(machines.first?.docker?.running == 1)
        #expect(machines.count == 2 && machines.last?.docker == nil)
        // Portainer still says "up", but its containers didn't answer: not shown as up.
        #expect(machines.last?.status == .unknown)
    }
}
