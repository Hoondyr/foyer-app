import Core
import SSHCore
import SharedUI
import SwiftUI

/// Journal lines from one source: a unit's Journal Logs, or System Logs. Level
/// with counts, time range, search, and Follow, which streams new lines (`journalctl -f`) over
/// one connection while on screen and the app is active.
struct JournalScreen: View {
    let instance: ServiceInstance
    let source: JournalSource
    let title: String
    @Environment(AppEnvironment.self) private var environment
    @Environment(FeedbackCenter.self) private var feedback
    @Environment(\.scenePhase) private var scenePhase
    @State private var entries: [JournalEntry]?
    /// What `entries` were read for: a change of source or range clears them first.
    @State private var loaded: LoadKey?
    @State private var usedSudo = false
    @State private var limited = false
    @State private var unavailable = false
    @State private var error: String?
    @State private var attempt = 0
    @State private var level: JournalLevel = .all
    @State private var range: JournalRange = .recent
    @State private var following = false
    @State private var search = ""

    /// The most lines kept on screen while following.
    static let keep = 2000

    struct LoadKey: Hashable {
        let attempt: Int
        let range: JournalRange
        let source: JournalSource
    }

    struct FollowKey: Hashable {
        let following: Bool
        let active: Bool
        /// The read it follows on from: a new read starts a new stream.
        let loaded: LoadKey?
    }

    var body: some View {
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button(following ? "Stop Following" : "Follow", systemImage: following ? "pause.circle" : "play.circle") {
                        following.toggle()
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu("Filter", systemImage: level == .all && range == .recent
                         ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill") {
                        let counts = Journal.counts(entries ?? [])
                        Picker("Level", selection: $level) {
                            Text("All (\(entries?.count ?? 0))").tag(JournalLevel.all)
                            Text("Warnings and Up (\(counts.warnings))").tag(JournalLevel.warnings)
                            Text("Errors (\(counts.errors))").tag(JournalLevel.errors)
                        }
                        Picker("Time", selection: $range) {
                            ForEach(JournalRange.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                    }
                }
            }
            .task(id: LoadKey(attempt: attempt, range: range, source: source)) {
                await load(LoadKey(attempt: attempt, range: range, source: source))
            }
            .task(id: FollowKey(following: following, active: scenePhase == .active, loaded: loaded)) {
                guard following, scenePhase == .active, loaded != nil else { return }
                await follow()
            }
    }

    @ViewBuilder private var content: some View {
        if let error {
            ToolErrorView(title: "Couldn't Load Logs", message: error) {
                self.error = nil
                attempt += 1
            }
        } else if unavailable {
            ContentUnavailableView("No Journal", systemImage: "list.bullet.rectangle",
                                   description: Text("\(instance.name) has no journalctl."))
        } else if let entries {
            let shown = Journal.filtered(entries, level: level, search: search)
            if shown.isEmpty {
                if !search.isEmpty {
                    ContentUnavailableView.search(text: search)
                } else {
                    ContentUnavailableView {
                        Label("No Lines", systemImage: "list.bullet.rectangle")
                    } description: {
                        Text(entries.isEmpty && !SSHScreens.isRoot(instance)
                             ? "You may only see your own logs. Add your user to the systemd-journal group to see all."
                             : "Nothing at this level in this time range.")
                    }
                }
            } else {
                ScrollViewReader { proxy in
                    List {
                        if limited {
                            Section {
                                Label("You see only your own logs. Add your user to the systemd-journal group to see all.",
                                      systemImage: "info.circle")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        ForEach(shown) { entry in
                            JournalRow(entry: entry)
                                .id(entry.id)
                        }
                    }
                    .listStyle(.plain)
                    .task(id: loaded) {
                        // After the first layout, so the jump lands.
                        await Task.yield()
                        if let last = shown.last?.id { proxy.scrollTo(last, anchor: .bottom) }
                    }
                    // New lines while following: stay at the end.
                    .onChange(of: shown.last?.id) { _, last in
                        guard following, let last else { return }
                        withAnimation { proxy.scrollTo(last, anchor: .bottom) }
                    }
                }
            }
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var address: @Sendable @MainActor () -> URL { environment.sshAddress(for: instance) }

    private func load(_ key: LoadKey) async {
        // Another source or range: don't show the old lines meanwhile.
        if loaded?.source != key.source || loaded?.range != key.range { entries = nil }
        let client = SSHCommandClient(instance: instance, address: address)
        do {
            let output = try await client.run(Journal.command(source: source, range: range, asRoot: SSHScreens.isRoot(instance)),
                                              limit: .seconds(20))
            let read = Journal.parse(output)
            unavailable = read.unavailable
            usedSudo = read.usedSudo
            limited = read.limited
            entries = read.entries
            loaded = key
            error = nil
        } catch {
            self.error = SSHCommandClient.message(for: error, instance: instance)
        }
        await client.close()
    }

    /// One `journalctl -f` stream from the last line read, with the same sudo choice as the load.
    /// Ends when Follow is turned off, the screen goes, the app leaves, or the source changes.
    private func follow() async {
        let client = SSHCommandClient(instance: instance, address: address)
        let key = loaded
        let command = Journal.followCommand(source: source, after: entries?.last?.cursor, sudo: usedSudo)
        do {
            for try await lines in client.lines(command) {
                // A late batch for a source or range that's no longer shown is dropped.
                guard !Task.isCancelled, loaded == key, var current = entries else { continue }
                let known = Set(current.suffix(500).map(\.cursor))
                let new = lines.compactMap(Journal.entry).filter { !known.contains($0.cursor) }
                guard !new.isEmpty else { continue }
                current.append(contentsOf: new)
                entries = Array(current.suffix(Self.keep))
            }
            if !Task.isCancelled, following {
                following = false
                feedback.fail("Stopped following: the server ended the stream")
            }
        } catch {
            if !Task.isCancelled, following {
                following = false
                feedback.fail("Stopped following: \(SSHCommandClient.message(for: error, instance: instance))")
            }
        }
        await client.close()
    }
}

private struct JournalRow: View {
    let entry: JournalEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(entry.date, format: .dateTime.month(.abbreviated).day().hour().minute().second())
                Text(entry.pid.map { "\(entry.identifier)[\($0)]" } ?? entry.identifier)
                    .lineLimit(1)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            Text(entry.message)
                .font(.footnote.monospaced())
                .foregroundStyle(entry.isError ? .red : entry.isWarning ? .orange : .primary)
                .lineLimit(6)
                .textSelection(.enabled)
        }
    }
}

/// The server's logs: System, SSH and Auth, or Kernel.
struct SystemLogsScreen: View {
    let instance: ServiceInstance
    @State private var source: JournalSource = .system

    var body: some View {
        JournalScreen(instance: instance, source: source, title: "System Logs")
            .safeAreaInset(edge: .top) {
                Picker("Source", selection: $source) {
                    ForEach(JournalSource.logs, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, 8)
                .background(.bar)
            }
    }
}
