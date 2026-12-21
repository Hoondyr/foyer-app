import Core
import SSHCore
import SharedUI
import SwiftUI

/// Pending package updates: apt, dnf or pacman, found on the server. Upgrade All
/// and Reboot open a terminal running `sudo`, so the password is typed there.
struct SystemUpdatesScreen: View {
    let instance: ServiceInstance
    @Environment(AppEnvironment.self) private var environment
    @State private var check: UpdateCheck?
    @State private var error: String?
    @State private var attempt = 0
    @State private var terminal: String?
    @State private var askingReboot = false

    var body: some View {
        content
            .navigationTitle("System Updates")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let check, let manager = check.manager, check.failure == nil, !SystemUpdates.appUpdates(check).isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Upgrade All", systemImage: "arrow.down.circle") {
                            let command = SystemUpdates.upgradeCommand(manager, packages: SystemUpdates.appUpdates(check).map(\.name),
                                                                       asRoot: SSHScreens.isRoot(instance))
                            terminal = SystemUpdates.terminalLine(command)
                        }
                    }
                }
            }
            .task(id: attempt) { await load() }
            .refreshable { await load() }
            .navigationDestination(item: $terminal) { command in
                SSHScreens.commandTerminal(instance: instance, command: command)
            }
    }

    @ViewBuilder private var content: some View {
        if let error {
            ToolErrorView(title: "Couldn't Load Updates", message: error) {
                self.error = nil
                attempt += 1
            }
        } else if let check {
            if let failure = check.failure {
                ToolErrorView(title: "Couldn't Check for Updates", message: failure) { attempt += 1 }
            } else if check.manager == nil {
                ContentUnavailableView("No Supported Package Manager", systemImage: "shippingbox",
                                       description: Text("Foyer knows apt, dnf and pacman."))
            } else {
                list(check)
            }
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func list(_ check: UpdateCheck) -> some View {
        List {
            if check.restartRequired {
                Section {
                    Label {
                        Text("Restart required")
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                    Button("Reboot", systemImage: "restart", role: .destructive) { askingReboot = true }
                        .confirmationDialog("Reboot?", isPresented: $askingReboot, titleVisibility: .visible) {
                            Button("Reboot", role: .destructive) { terminal = Power.reboot.command(asRoot: SSHScreens.isRoot(instance)) }
                        } message: {
                            Text(SSHScreens.powerMessage(.reboot, instance: instance))
                        }
                }
            }
            if check.updates.isEmpty {
                Section {
                    ContentUnavailableView("Up to Date", systemImage: "checkmark.circle")
                }
            } else {
                Section {
                    ForEach(check.updates) { update in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(update.name)
                                .font(.subheadline)
                            Text([update.current, update.available].compactMap(\.self).joined(separator: " → "))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                } header: {
                    Text(check.updates.count == 1 ? "1 update" : "\(check.updates.count) updates")
                } footer: {
                    let kernels = check.updates.count - SystemUpdates.appUpdates(check).count
                    let parts: [String?] = [
                        check.manager == .apt ? "From the server's last package list refresh. Upgrade All refreshes it first." : nil,
                        kernels > 0 ? "Upgrade All leaves out kernel updates. Install those yourself in the Terminal." : nil,
                        "Upgrades run in tmux when the server has it, so they keep going in the background.",
                    ]
                    Text(parts.compactMap(\.self).joined(separator: " "))
                }
            }
        }
    }

    private func load() async {
        let client = SSHCommandClient(instance: instance, address: environment.sshAddress(for: instance))
        do {
            let output = try await client.run(SystemUpdates.command, limit: .seconds(90))
            check = SystemUpdates.parse(output)
            error = nil
        } catch {
            if !Task.isCancelled { self.error = SSHCommandClient.message(for: error, instance: instance) }
        }
        await client.close()
    }
}
