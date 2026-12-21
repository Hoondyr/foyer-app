import Core
import Foundation

/// A Portainer server's Docker environments as Home's machines, with live container counts.
public struct PortainerMachines: MachineSource {
    let server: ServerTag
    let client: any PortainerServicing

    public init(server: ServerTag, client: any PortainerServicing) {
        self.server = server
        self.client = client
    }

    public func machines() async throws(APIError) -> [MachineSummary] {
        let environments = try await client.environments()
        let client = client
        // Each child returns its own environment with its answer: never match back by order.
        let found = await withTaskGroup(of: (Int, [DockerContainer]?, String?, [PortainerStack]?, Int64?).self) { group in
            for environment in environments where environment.status == .up {
                group.addTask {
                    async let containers = try? client.containers(env: environment.id)
                    async let name = try? client.dockerInfoName(env: environment.id)
                    // Stopped stacks have no containers, so only Portainer's list knows them.
                    async let stacks = try? client.stacks(env: environment.id)
                    async let imagesBytes = try? client.imagesDiskUsage(env: environment.id)
                    let dockerName = await name
                    return (environment.id, await containers, dockerName ?? nil, await stacks, await imagesBytes)
                }
            }
            var answers: [Int: (containers: [DockerContainer]?, name: String?, stacks: [PortainerStack]?, imagesBytes: Int64?)] = [:]
            for await (id, containers, name, stacks, imagesBytes) in group { answers[id] = (containers, name, stacks, imagesBytes) }
            return answers
        }
        if Task.isCancelled { throw .cancelled }
        return environments.map { environment in
            let answer = found[environment.id]
            // Portainer can still call an environment up after its agent stopped answering.
            let answered = environment.status != .up || answer?.containers != nil
            return MachineSummary(
                id: MachineID(server: server.id, key: String(environment.id)),
                name: environment.name,
                host: environment.host,
                status: answered ? environment.status : .unknown,
                kindID: "portainer",
                serverName: server.name,
                role: .docker,
                docker: answer?.containers.map { containers in
                    var summary = Self.summary(containers, stacks: answer?.stacks ?? [])
                    summary.imagesBytes = answer?.imagesBytes
                    return summary
                },
                dockerName: answer?.name
            )
        }
    }

    /// Stacks are Portainer's stacks plus compose projects it doesn't manage; one runs when
    /// Portainer calls it active or any of its containers runs.
    static func summary(_ containers: [DockerContainer], stacks portainerStacks: [PortainerStack] = []) -> DockerSummary {
        let byProject = Dictionary(grouping: containers.filter { $0.stack != nil }, by: { $0.stack ?? "" })
        let active = Set(portainerStacks.filter { $0.status == .active }.map(\.name))
        let names = Set(byProject.keys).union(portainerStacks.map(\.name))
        let running = names.filter { name in active.contains(name) || byProject[name]?.contains { $0.state.isRunning } == true }
        return DockerSummary(
            running: containers.filter { $0.state.isRunning }.count,
            stopped: containers.filter { !$0.state.isRunning }.count,
            unhealthy: containers.filter { $0.health == .unhealthy }.count,
            failed: containers.filter(\.failed).count,
            stacks: names.count,
            runningStacks: running.count
        )
    }
}
