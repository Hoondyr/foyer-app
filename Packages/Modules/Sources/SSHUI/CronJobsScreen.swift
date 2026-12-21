import Core
import SSHCore
import SharedUI
import SwiftUI

/// The signed-in user's crontab, plus the system's jobs read-only. Every save
/// reads the crontab again first and applies the change to that copy, so a change made on the
/// server since isn't lost.
struct CronJobsScreen: View {
    let instance: ServiceInstance
    @Environment(AppEnvironment.self) private var environment
    @Environment(FeedbackCenter.self) private var feedback
    @State private var crontab: Crontab?
    @State private var system: [SystemCronJob] = []
    @State private var error: String?
    @State private var attempt = 0
    @State private var editing: Editing?
    @State private var deleting: CrontabJob?

    /// The editor sheet: a new job, or an existing one.
    struct Editing: Identifiable {
        let job: CrontabJob?
        var id: Int { job?.index ?? -1 }
    }

    static let changedMessage = "The crontab changed on the server. Try again."

    var body: some View {
        content
            .navigationTitle("Cron Jobs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if crontab != nil {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Add Job", systemImage: "plus") { editing = Editing(job: nil) }
                    }
                }
            }
            .task(id: attempt) { await load() }
            .refreshable { await load() }
            .sheet(item: $editing) { editing in
                if let job = editing.job {
                    CronJobEditor(title: "Edit Job", schedule: job.schedule.text, command: job.command) { schedule, command in
                        await write("Job saved", job: job) { $0.replacing(index: job.index, schedule: schedule, command: command) }
                    }
                } else {
                    CronJobEditor(title: "New Job") { schedule, command in
                        await write("Job added", job: nil) { $0.appending(schedule: schedule, command: command) }
                    }
                }
            }
    }

    @ViewBuilder private var content: some View {
        if let error {
            ToolErrorView(title: "Couldn't Load Cron Jobs", message: error) {
                self.error = nil
                attempt += 1
            }
        } else if let crontab {
            List {
                Section("Your Jobs") {
                    if crontab.jobs.isEmpty {
                        Text("No jobs yet")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(crontab.jobs) { job in
                        Button { editing = Editing(job: job) } label: {
                            CronJobRow(schedule: job.schedule, command: job.command, user: nil)
                        }
                        .tint(.primary)
                        .contextMenu {
                            Button("Edit", systemImage: "pencil") { editing = Editing(job: job) }
                            Divider()
                            Button("Delete", systemImage: "trash", role: .destructive) { deleting = job }
                        }
                        .confirmation("Delete This Job?", for: job, pending: $deleting) { pending in
                            Button("Delete", role: .destructive) { Task { await delete(pending) } }
                        } message: { pending in
                            Text(pending.command)
                        }
                    }
                }
                if !system.isEmpty {
                    Section {
                        ForEach(system) { job in
                            CronJobRow(schedule: job.schedule, command: job.command, user: job.user)
                        }
                    } header: {
                        Text("System")
                    } footer: {
                        Text("From /etc/crontab and /etc/cron.d. Read-only.")
                    }
                }
            }
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var address: @Sendable @MainActor () -> URL { environment.sshAddress(for: instance) }

    private func load() async {
        let client = SSHCommandClient(instance: instance, address: address)
        do {
            let user = try await client.run(CronCommands.userList)
            let systemOutput = try await client.run(CronCommands.systemList)
            crontab = Crontab(parsing: user)
            system = CronCommands.parseSystem(systemOutput)
            error = nil
        } catch {
            self.error = SSHCommandClient.message(for: error, instance: instance)
        }
        await client.close()
    }

    /// Reads the crontab again and, when the job being changed is still on the same line,
    /// applies the change to that fresh copy and writes it. Returns an error to show, or nil.
    private func write(_ done: String, job: CrontabJob?, change: (Crontab) -> Crontab) async -> String? {
        let client = SSHCommandClient(instance: instance, address: address)
        defer { Task { await client.close() } }
        do {
            let fresh = Crontab(parsing: try await client.run(CronCommands.userList))
            if let job, !fresh.holds(job) {
                crontab = fresh
                return Self.changedMessage
            }
            let updated = change(fresh)
            let output = try await client.run("{ " + CronCommands.write(updated) + "} 2>&1; echo \"@@exit $?\"", dropOnError: false)
            let lines = output.split(whereSeparator: \.isNewline).map(String.init)
            guard lines.last == "@@exit 0" else {
                let message = lines.filter { !$0.hasPrefix("@@exit") }.joined(separator: " ")
                return message.isEmpty ? "The server's crontab refused the change." : message
            }
            crontab = updated
            feedback.succeed(done)
            return nil
        } catch {
            return SSHCommandClient.message(for: error, instance: instance)
        }
    }

    private func delete(_ job: CrontabJob) async {
        if let message = await write("Job deleted", job: job, change: { $0.removing(index: job.index) }) {
            feedback.fail(message)
        }
    }
}

private struct CronJobRow: View {
    let schedule: CronSchedule
    let command: String
    let user: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(schedule.description)
                Spacer(minLength: 8)
                if let user {
                    Text(user)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Text(command)
                .font(.footnote.monospaced())
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(.secondary)
            if let next = schedule.nextRun(after: .now, calendar: .current) {
                Text("Next: \(next, format: .relative(presentation: .named))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
