import Core
import Foundation
import PortainerCore
import SharedUI
import SwiftUI

/// Registers Portainer: Docker environments for Home, and their containers.
/// Signs in with a Portainer access token.
public struct PortainerModule: ServiceModule {
    public static let kind = ServiceKind(
        id: "portainer", displayName: "Portainer", systemImage: "shippingbox", defaultPort: 9443,
        webLinks: webLinks, signIn: .apiKey,
        probe: ProbeRule(path: "api/system/status", expect: .version),
        machineLink: "#!/{id}/docker/containers"
    )

    static let webLinks: [WebLink] = [
        WebLink(title: "Stacks", path: "#!/home", systemImage: "square.stack.3d.up"),
        WebLink(title: "Environments", path: "#!/endpoints", systemImage: "server.rack"),
        WebLink(title: "Settings", path: "#!/settings", systemImage: "gearshape"),
    ]

    public init() {}

    public var kind: ServiceKind { Self.kind }

    public func librarySection(for instances: [ServiceInstance], context: ServiceContext) -> LibrarySection? { nil }
    public func calendarSource(for instance: ServiceInstance, context: ServiceContext) -> (any CalendarSource)? { nil }
    public func activitySource(for instance: ServiceInstance, context: ServiceContext) -> (any ActivitySource)? { nil }

    public func testConnection(baseURL: URL, apiKey: String, context: ServiceContext) async throws(APIError) -> String {
        let client = PortainerClient(http: context.http, connection: Connection(baseURL: baseURL, apiKey: apiKey))
        let version = try await client.version()
        // The status page is public; listing environments proves the token works.
        _ = try await client.environments()
        return "Portainer \(version)"
    }

    public func machineSource(for instance: ServiceInstance, context: ServiceContext) -> (any MachineSource)? {
        PortainerMachines(server: ServerTag(id: instance.id, name: instance.name), client: LazyPortainerClient(instance: instance, context: context))
    }

    @MainActor public func machineScreen(for machine: MachineSummary, instance: ServiceInstance, context: ServiceContext) -> AnyView? {
        AnyView(PortainerMachineScreen(machine: machine, instance: instance, client: LazyPortainerClient(instance: instance, context: context), webBase: instance.baseURL))
    }

    @MainActor public func machineTiles(for machine: MachineSummary, instance: ServiceInstance, context: ServiceContext) -> [MachineTile] {
        PortainerTiles.tiles(machine: machine, instance: instance, client: LazyPortainerClient(instance: instance, context: context), webBase: instance.baseURL)
    }

    @MainActor public func machineCardDetails(for machine: MachineSummary, instance: ServiceInstance, context: ServiceContext) -> AnyView? {
        AnyView(Text([instance.name, machine.host ?? machine.dockerName].compactMap(\.self).joined(separator: " · "))
            .font(.footnote).foregroundStyle(.secondary))
    }

    @MainActor public func machineShortcuts(for machine: MachineSummary, instance: ServiceInstance, context: ServiceContext) -> [MachineShortcut] {
        guard machine.status == .up else { return [] }
        let client = LazyPortainerClient(instance: instance, context: context)
        let containers = PortainerScreens.containers(machine: machine, instance: instance, client: client, webBase: instance.baseURL)
        return [
            MachineShortcut(title: "Containers", systemImage: "shippingbox", destination: AnyView(containers)),
            MachineShortcut(title: "Stacks", systemImage: "square.stack.3d.up", destination: AnyView(PortainerScreens.stacks(machine: machine, instance: instance, client: client, webBase: instance.baseURL))),
        ]
    }
}

/// Resolves the connection (main or fallback URL, saved token) on every call.
struct LazyPortainerClient: PortainerServicing {
    let instance: ServiceInstance
    let context: ServiceContext

    private func client() async throws(APIError) -> PortainerClient {
        PortainerClient(http: context.http, connection: try await context.connections.connection(for: instance))
    }

    func environments() async throws(APIError) -> [PortainerEnvironment] { try await client().environments() }
    func dockerInfoName(env: Int) async throws(APIError) -> String? { try await client().dockerInfoName(env: env) }
    func containers(env: Int) async throws(APIError) -> [DockerContainer] { try await client().containers(env: env) }
    func inspect(env: Int, id: String) async throws(APIError) -> ContainerDetails { try await client().inspect(env: env, id: id) }
    func perform(_ action: ContainerAction, env: Int, id: String) async throws(APIError) { try await client().perform(action, env: env, id: id) }
    func recreate(env: Int, id: String, pullImage: Bool) async throws(APIError) -> String { try await client().recreate(env: env, id: id, pullImage: pullImage) }
    func rename(env: Int, id: String, to name: String) async throws(APIError) { try await client().rename(env: env, id: id, to: name) }
    func remove(env: Int, id: String, volumes: Bool) async throws(APIError) { try await client().remove(env: env, id: id, volumes: volumes) }
    func logs(env: Int, id: String, tail: LogTail, since: String?) async throws(APIError) -> [LogLine] { try await client().logs(env: env, id: id, tail: tail, since: since) }
    func stats(env: Int, id: String) async throws(APIError) -> StatsSample { try await client().stats(env: env, id: id) }
    func version() async throws(APIError) -> String { try await client().version() }
    func openConsole(env: Int, id: String) async throws(APIError) -> ExecConsole { try await client().openConsole(env: env, id: id) }
    func resizeExec(env: Int, exec: String, cols: Int, rows: Int) async throws(APIError) {
        try await client().resizeExec(env: env, exec: exec, cols: cols, rows: rows)
    }
    func stacks(env: Int) async throws(APIError) -> [PortainerStack] { try await client().stacks(env: env) }
    func stackFile(id: Int) async throws(APIError) -> String { try await client().stackFile(id: id) }
    func startStack(id: Int, env: Int) async throws(APIError) { try await client().startStack(id: id, env: env) }
    func stopStack(id: Int, env: Int) async throws(APIError) { try await client().stopStack(id: id, env: env) }
    func updateStack(id: Int, env: Int, file: String, variables: [StackVariable], options: StackDeployOptions) async throws(APIError) {
        try await client().updateStack(id: id, env: env, file: file, variables: variables, options: options)
    }
    func gitRedeploy(id: Int, env: Int, git: StackGit, variables: [StackVariable], options: StackDeployOptions) async throws(APIError) {
        try await client().gitRedeploy(id: id, env: env, git: git, variables: variables, options: options)
    }
    func deleteStack(id: Int, env: Int) async throws(APIError) { try await client().deleteStack(id: id, env: env) }
    func createStack(env: Int, name: String, file: String, variables: [StackVariable]) async throws(APIError) -> PortainerStack {
        try await client().createStack(env: env, name: name, file: file, variables: variables)
    }
    func images(env: Int) async throws(APIError) -> [DockerImage] { try await client().images(env: env) }
    func pullImage(env: Int, reference: String) async throws(APIError) { try await client().pullImage(env: env, reference: reference) }
    func removeImage(env: Int, id: String) async throws(APIError) { try await client().removeImage(env: env, id: id) }
    func pruneImages(env: Int) async throws(APIError) -> PruneResult { try await client().pruneImages(env: env) }
    func imagesDiskUsage(env: Int) async throws(APIError) -> Int64 { try await client().imagesDiskUsage(env: env) }
    func volumes(env: Int) async throws(APIError) -> [DockerVolume] { try await client().volumes(env: env) }
    func removeVolume(env: Int, name: String) async throws(APIError) { try await client().removeVolume(env: env, name: name) }
    func pruneVolumes(env: Int) async throws(APIError) -> PruneResult { try await client().pruneVolumes(env: env) }
    func networks(env: Int) async throws(APIError) -> [DockerNetwork] { try await client().networks(env: env) }
    func removeNetwork(env: Int, id: String) async throws(APIError) { try await client().removeNetwork(env: env, id: id) }
    func registryDigest(env: Int, reference: String, auth: String?) async throws(APIError) -> String {
        try await client().registryDigest(env: env, reference: reference, auth: auth)
    }
}
