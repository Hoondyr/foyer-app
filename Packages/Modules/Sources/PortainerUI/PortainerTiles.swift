import Core
import PortainerCore
import SharedUI
import SwiftUI

/// Portainer's tiles on a machine screen for the machine's environment: Containers, Stacks,
/// Images, Volumes, Networks and Updates.
enum PortainerTiles {
    @MainActor
    static func tiles(machine: MachineSummary, instance: ServiceInstance, client: any PortainerServicing, webBase: URL?) -> [MachineTile] {
        let docker = machine.docker
        let containersBadge: String? = docker.map { docker in
            docker.isTroubled
                ? [docker.unhealthy > 0 ? "\(docker.unhealthy) unhealthy" : nil, docker.failed > 0 ? "\(docker.failed) failed" : nil].compactMap(\.self).joined(separator: ", ")
                : "\(docker.running) of \(docker.running + docker.stopped) running"
        } ?? "Can't reach"
        let env = Int(machine.id.key) ?? 0
        let prefix = "portainer.\(machine.id.server).\(machine.id.key)"
        let updates = ImageUpdateCache.shared.results(server: instance.id, env: env)?.statuses.values.filter { $0 == .updateAvailable }.count
        let server = instance.id
        Task {
            await ImageUpdateCache.shared.refreshIfDue(server: server, env: env, client: client) {
                RegistryCredentialStore(secrets: KeychainStore(), server: server).load()
            }
        }
        return [
            MachineTile(
                id: "portainer.containers.\(machine.id.server).\(machine.id.key)", title: "Containers", systemImage: "shippingbox",
                badge: containersBadge, troubled: docker?.isTroubled ?? true, order: .containers,
                destination: AnyView(PortainerScreens.containers(machine: machine, instance: instance, client: client, webBase: webBase))
            ),
            MachineTile(
                id: "portainer.stacks.\(machine.id.server).\(machine.id.key)", title: "Stacks", systemImage: "square.stack.3d.up",
                badge: docker.flatMap { $0.stacks > 0 ? "\($0.runningStacks) of \($0.stacks) running" : nil },
                order: .stacks,
                destination: AnyView(PortainerScreens.stacks(machine: machine, instance: instance, client: client, webBase: webBase))
            ),
            MachineTile(
                id: "\(prefix).images", title: "Images", systemImage: "opticaldisc",
                badge: docker?.imagesBytes.map { $0.formatted(.byteCount(style: .file)) }, order: .images,
                destination: AnyView(ImagesScreen(env: env, client: client, webBase: webBase, server: instance.id))
            ),
            MachineTile(
                id: "\(prefix).volumes", title: "Volumes", systemImage: "externaldrive", order: .images,
                destination: AnyView(VolumesScreen(env: env, client: client, webBase: webBase))
            ),
            MachineTile(
                id: "\(prefix).networks", title: "Networks", systemImage: "network", order: .images,
                destination: AnyView(NetworksScreen(env: env, client: client, webBase: webBase))
            ),
            MachineTile(
                id: "\(prefix).updates", title: "Updates", systemImage: "arrow.up.circle",
                badge: updates.map { $0 == 0 ? "Up to date" : $0 == 1 ? "1 update" : "\($0) updates" } ?? "Check",
                order: .updates,
                destination: AnyView(UpdatesScreen(server: instance.id, env: env, client: client))
            ),
        ]
    }
}

/// A Portainer environment with no Beszel machine: its status and Portainer's tiles.
struct PortainerMachineScreen: View {
    let machine: MachineSummary
    let instance: ServiceInstance
    let client: any PortainerServicing
    let webBase: URL?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                MachineHeader(machine: machine) {
                    Text([instance.name, machine.host ?? machine.dockerName].compactMap(\.self).joined(separator: " · "))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                MachineTileGrid(tiles: PortainerTiles.tiles(machine: machine, instance: instance, client: client, webBase: webBase))
            }
            .padding(.horizontal)
            .padding(.bottom, 24)
        }
        .machineScreenChrome(title: machine.name)
    }
}

/// Builds Portainer screens for a machine.
enum PortainerScreens {
    @MainActor
    static func containers(machine: MachineSummary, instance: ServiceInstance, client: any PortainerServicing, webBase: URL?) -> some View {
        ContainersScreen(
            title: machine.name, env: Int(machine.id.key) ?? 0, host: machine.host ?? webBase?.host(),
            client: client, webBase: webBase, server: instance.id
        )
    }

    @MainActor
    static func stacks(machine: MachineSummary, instance: ServiceInstance, client: any PortainerServicing, webBase: URL?) -> some View {
        StacksScreen(title: machine.name, env: Int(machine.id.key) ?? 0, host: machine.host ?? webBase?.host(), client: client, webBase: webBase, server: instance.id)
    }
}
