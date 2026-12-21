import Core
import SSHCore
import SharedUI
import SwiftUI

/// The host's server tools: Processes, System Updates, then Systemd, System Logs, tmux, Authorized Keys and Cron Jobs.
struct ToolsScreen: View {
    let instance: ServiceInstance

    var body: some View {
        List {
            NavigationLink { ProcessesScreen(instance: instance) } label: {
                Label("Processes", systemImage: "cpu")
            }
            NavigationLink { SystemUpdatesScreen(instance: instance) } label: {
                Label("System Updates", systemImage: "arrow.down.circle")
            }
            NavigationLink { SystemdScreen(instance: instance) } label: {
                Label("Systemd", systemImage: "gearshape.2")
            }
            NavigationLink { SystemLogsScreen(instance: instance) } label: {
                Label("System Logs", systemImage: "doc.text.magnifyingglass")
            }
            NavigationLink { TmuxScreen(instance: instance) } label: {
                Label("tmux", systemImage: "rectangle.split.3x1")
            }
            NavigationLink { AuthorizedKeysScreen(instance: instance) } label: {
                Label("Authorized Keys", systemImage: "key")
            }
            NavigationLink { CronJobsScreen(instance: instance) } label: {
                Label("Cron Jobs", systemImage: "clock.badge")
            }
        }
        .navigationTitle("Tools")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A tool's error: what went wrong, and Try Again.
struct ToolErrorView: View {
    let title: String
    let message: String
    let retry: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: "exclamationmark.triangle")
        } description: {
            Text(message)
        } actions: {
            Button("Try Again", action: retry)
                .buttonStyle(.borderedProminent)
        }
    }
}

extension AppEnvironment {
    /// The address the app uses for this host now (the fallback when away).
    func sshAddress(for instance: ServiceInstance) -> @Sendable @MainActor () -> URL {
        { [self] in activeRoutes[instance.id] ?? instance.baseURL }
    }
}
