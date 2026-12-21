import Core
import SwiftUI

/// Settings > Linked Machines: which Docker machine (a Portainer environment) joins each
/// metrics machine's card (Beszel) on Home. Automatic matches by name or address. Lives in
/// Settings rather than on the card's long-press.
struct LinkedMachinesScreen: View {
    @Environment(AppEnvironment.self) private var environment
    @AppStorage("servers.machineLinks") private var links = MachineLinks()
    @State private var machines: Loadable<[MachineSummary]> = .loading(previous: nil)

    private var all: [MachineSummary] { machines.value ?? [] }
    private var metrics: [MachineSummary] { sorted(all.filter { $0.role == .metrics }) }
    private var dockers: [MachineSummary] { sorted(all.filter { $0.role == .docker }) }

    var body: some View {
        List {
            if case let .failed(error, _) = machines, all.isEmpty {
                ContentUnavailableView("Couldn't Load Machines", systemImage: "exclamationmark.triangle",
                                       description: Text(error.userMessage))
            } else if machines.value != nil, metrics.isEmpty || dockers.isEmpty {
                ContentUnavailableView("Nothing to Link", systemImage: "link",
                                       description: Text("Linking needs a machine from Beszel and one from Portainer."))
            } else if machines.value == nil {
                ProgressView().frame(maxWidth: .infinity)
            } else {
                Section {
                    ForEach(metrics) { machine in
                        Picker(name(machine, among: metrics), selection: Binding(
                            get: { links.linked(for: machine.id) },
                            set: { links.set($0, for: machine.id) }
                        )) {
                            Text(automaticName(for: machine).map { "Automatic (\($0))" } ?? "Automatic").tag(MachineLinks.Link.automatic)
                            Text("None").tag(MachineLinks.Link.unlinked)
                            if case let .docker(id) = links.linked(for: machine.id), !dockers.contains(where: { $0.id == id }) {
                                Text("Saved Environment").tag(links.linked(for: machine.id))
                            }
                            ForEach(dockers) { docker in
                                Text(name(docker, among: dockers)).tag(MachineLinks.Link.docker(docker.id))
                            }
                        }
                    }
                } footer: {
                    Text("The Docker environment shown on each machine's card on Home. Automatic picks the one with the same name or address.")
                }
            }
        }
        .navigationTitle("Linked Machines")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }

    /// The environment Automatic would join to this machine now.
    private func automaticName(for machine: MachineSummary) -> String? {
        var automatic = links
        automatic.clear(machine.id)
        return MachineMerge.merge(all, links: automatic)
            .first { $0.id == machine.id }?
            .joined.first { $0.role == .docker }?.name
    }

    private func name(_ machine: MachineSummary, among list: [MachineSummary]) -> String {
        list.count(where: { $0.name == machine.name }) > 1 ? "\(machine.name) (\(machine.serverName))" : machine.name
    }

    private func sorted(_ list: [MachineSummary]) -> [MachineSummary] {
        list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func load() async {
        var found: [MachineSummary] = []
        var firstError: APIError?
        for (_, source) in environment.machineSources() {
            do { found += try await source.machines() } catch { firstError = firstError ?? error }
        }
        if found.isEmpty, let firstError {
            machines = .failed(firstError, previous: machines.value)
        } else {
            machines = .loaded(found)
        }
    }
}
