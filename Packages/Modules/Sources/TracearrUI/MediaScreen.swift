import Core
import SharedUI
import SwiftUI
import TracearrCore

/// Tracearr's screen: Streams (live, with Stop Stream), History and Violations, for one
/// Tracearr server (a switch picks it when there are several).
struct MediaScreen: View {
    enum Segment: String, CaseIterable {
        case streams, history, violations, stats

        var title: String {
            switch self {
            case .streams: "Streams"
            case .history: "History"
            case .violations: "Violations"
            case .stats: "Stats"
            }
        }
    }

    let instances: [ServiceInstance]

    @Environment(AppEnvironment.self) private var environment
    @AppStorage("tracearr.segment") private var segment = Segment.streams
    @AppStorage("tracearr.server") private var savedServer = ""

    private var enabled: [ServiceInstance] { instances.filter(\.isEnabled) }

    private var current: ServiceInstance? {
        enabled.first { $0.id.uuidString == savedServer } ?? enabled.first
    }

    var body: some View {
        Group {
            if let current, let server = environment.tracearrServers([current]).first {
                MediaContent(server: server, instances: instances, segment: $segment)
                    .id(MediaKey(server: current.id, revision: environment.instances.revision, route: environment.routeRevision(for: current.id)))
            } else {
                ContentUnavailableView("No Tracearr Server", systemImage: "play.tv", description: Text("Turn on a Tracearr server in Settings."))
            }
        }
        .navigationTitle(enabled.count > 1 ? (current?.name ?? "Media") : "Media")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if enabled.count > 1 {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Picker("Server", selection: Binding(get: { current?.id.uuidString ?? "" }, set: { savedServer = $0 })) {
                            ForEach(enabled) { Text($0.name).tag($0.id.uuidString) }
                        }
                    } label: {
                        Label(current?.name ?? "Server", systemImage: "server.rack")
                    }
                }
            }
        }
    }

    private struct MediaKey: Hashable {
        let server: UUID
        let revision: Int
        let route: Int
    }
}

/// The three segments for one Tracearr server. Each keeps its model while the screen lives.
private struct MediaContent: View {
    let server: TracearrServer
    let instances: [ServiceInstance]
    @Binding var segment: MediaScreen.Segment

    @State private var streams: StreamsModel
    @State private var history: HistoryModel
    @State private var violations: ViolationsModel
    @State private var stats: StatsModel
    @State private var users: [TracearrUser] = []

    init(server: TracearrServer, instances: [ServiceInstance], segment: Binding<MediaScreen.Segment>) {
        self.server = server
        self.instances = instances
        _segment = segment
        _streams = State(initialValue: StreamsModel(server: server))
        _history = State(initialValue: HistoryModel(server: server))
        _violations = State(initialValue: ViolationsModel(server: server))
        _stats = State(initialValue: StatsModel(server: server))
    }

    var body: some View {
        Group {
            switch segment {
            case .streams: StreamsList(model: streams, instances: instances) { picker }
            case .history: HistoryPlays(model: history, server: server, instances: instances) { picker }
            case .violations: ViolationsList(model: violations, server: server) { picker }
            case .stats: StatsList(model: stats, instances: instances) { picker }
            }
        }
        .toolbar {
            if segment == .history {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Picker("User", selection: Binding(get: { history.userID ?? "" }, set: { id in
                            Task { await history.setUser(id.isEmpty ? nil : id) }
                        })) {
                            Text("Everyone").tag("")
                            ForEach(users) { Text($0.name).tag($0.id) }
                        }
                    } label: {
                        Label("Filter", systemImage: history.userID == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                    }
                    .task { if users.isEmpty { users = (try? await server.client.users()) ?? [] } }
                }
            } else if segment == .stats {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Picker("Period", selection: Binding(get: { stats.period }, set: { period in
                            Task { await stats.setPeriod(period) }
                        })) {
                            ForEach(TracearrPeriod.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                    } label: {
                        Label(stats.period.title, systemImage: "calendar.badge.clock")
                    }
                }
            }
        }
    }

    private var picker: some View {
        Picker("View", selection: $segment) {
            ForEach(MediaScreen.Segment.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        .listHeaderRow()
    }
}

/// A first load, an error with nothing to show, or an empty list, as a row under the switch.
struct ListState: View {
    let error: APIError?
    let emptyTitle: String
    let emptyImage: String
    let retry: @MainActor () async -> Void

    var body: some View {
        Group {
            if let error {
                ContentUnavailableView {
                    Label("Couldn't Load", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(error.userMessage)
                } actions: {
                    Button("Try Again") { Task { await retry() } }
                        .buttonStyle(.borderedProminent)
                }
            } else {
                ContentUnavailableView(emptyTitle, systemImage: emptyImage)
            }
        }
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }
}

struct Spinner: View {
    var body: some View {
        ProgressView()
            .frame(maxWidth: .infinity)
            .padding(.vertical, 24)
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }
}

/// Live streams, polled every 5 seconds while shown, with today's numbers on top and a
/// warning per media server that needs attention.
struct StreamsList<Header: View>: View {
    let model: StreamsModel
    let instances: [ServiceInstance]
    @ViewBuilder let header: () -> Header

    @Environment(\.scenePhase) private var scenePhase
    @State private var stopping: TracearrStreamRow?

    var body: some View {
        List {
            header()
            if let today = model.today {
                VStack(alignment: .leading, spacing: 8) {
                    TodayNumbers(today: today)
                    // Tracearr counts a play and its watch time once it ends, and refreshes
                    // these numbers about once a minute.
                    Text("Plays and watch time count once a play ends.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .listRowSeparator(.hidden)
            }
            ForEach(model.warnings, id: \.self) { warning in
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .symbolRenderingMode(.multicolor)
                    .foregroundStyle(.orange)
                    .font(.subheadline)
            }
            switch model.state {
            case .idle, .loading(.none): Spinner()
            case let .failed(error, .none): ListState(error: error, emptyTitle: "", emptyImage: "", retry: model.load)
            default:
                if model.rows.isEmpty {
                    ListState(error: nil, emptyTitle: "Nothing Playing", emptyImage: "play.slash", retry: model.load)
                }
                ForEach(model.rows) { row in
                    NavigationLink {
                        StreamScreen(row: row, instances: instances, live: true)
                    } label: {
                        StreamRowView(row: row, showsServer: model.showsServerNames)
                    }
                    .contextMenu {
                        Button("Copy Title", systemImage: "doc.on.doc") { UIPasteboard.general.string = row.stream.title }
                        Divider()
                        Button("Stop Stream", systemImage: "stop.fill", role: .destructive) { stopping = row }
                    }
                }
            }
        }
        .listStyle(.plain)
        .safeAreaInset(edge: .top, spacing: 0) {
            if case let .failed(error, .some) = model.state { ErrorBanner(message: error.userMessage) }
        }
        .refreshable { await model.load() }
        .task(id: scenePhase == .active) {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                await model.load()
                try? await Task.sleep(for: .seconds(5))
            }
        }
        .sheet(item: $stopping) { row in
            StopStreamSheet(title: row.stream.title) { message in await model.stop(row, message: message) }
        }
    }
}

/// Plays, newest first, the next page loading at the end of the list.
private struct HistoryPlays<Header: View>: View {
    let model: HistoryModel
    let server: TracearrServer
    let instances: [ServiceInstance]
    @ViewBuilder let header: () -> Header

    var body: some View {
        List {
            header()
            // Tracearr's API lists a play once it has run 2 minutes or been watched; plays
            // going now come from the live streams.
            Text("Plays show here once they've run 2 minutes. What's playing now is at the top.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .listRowSeparator(.hidden)
            switch model.state {
            case .idle, .loading(.none): Spinner()
            case let .failed(error, .none): ListState(error: error, emptyTitle: "", emptyImage: "", retry: model.loadFirst)
            default:
                if model.items.isEmpty {
                    ListState(error: nil, emptyTitle: "No History", emptyImage: "clock.arrow.circlepath", retry: model.loadFirst)
                }
                ForEach(model.items) { play in
                    let row = TracearrStreamRow(server: server.tag, baseURL: server.baseURL, stream: play.stream)
                    NavigationLink {
                        StreamScreen(row: row, instances: instances, live: false, play: play)
                    } label: {
                        PlayRow(row: row, play: play)
                    }
                    .contextMenu {
                        Button("Copy Title", systemImage: "doc.on.doc") { UIPasteboard.general.string = play.stream.title }
                    }
                    .onAppear { if play.id == model.items.last?.id { Task { await model.loadMore() } } }
                }
                PageFooter(loading: model.loadingMore, error: model.pageError, retry: model.loadMore)
            }
        }
        .listStyle(.plain)
        .safeAreaInset(edge: .top, spacing: 0) {
            if case let .failed(error, .some) = model.state { ErrorBanner(message: error.userMessage) }
        }
        .refreshable { await model.loadFirst() }
        // Each time History shows, so plays that started or ended meanwhile appear.
        .task { await model.loadFirst() }
    }
}

/// A play: poster, title, the user, when, and how much was watched.
struct PlayRow: View {
    let row: TracearrStreamRow
    let play: TracearrPlay

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            PosterView(source: row.posterURL.map { ImageSource(url: $0) }, width: 44, aspectRatio: play.stream.mediaType == "track" ? 1 : 2.0 / 3.0)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(play.stream.title).font(.body).lineLimit(1)
                    if play.watched {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .font(.footnote)
                            .accessibilityLabel("Watched")
                    }
                }
                if !play.stream.subtitle.isEmpty {
                    Text(play.stream.subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                Text(line).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var line: String {
        var parts = [play.stream.username, play.stream.startedAt.formatted(.relative(presentation: .named))]
        if play.isActive {
            // Tracearr adds up the watched time only when the play ends.
            var now = play.stream.isPaused ? "Paused" : "Playing"
            if let percent = play.percentComplete { now += " (\((percent / 100).formatted(.percent.precision(.fractionLength(0)))))" }
            parts.append(now)
            return parts.joined(separator: " · ")
        }
        var watched = TracearrFormat.duration(milliseconds: play.watchedMS)
        if let percent = play.percentComplete { watched += " (\((percent / 100).formatted(.percent.precision(.fractionLength(0)))))" }
        parts.append(watched)
        return parts.joined(separator: " · ")
    }
}

/// The row after the last item: a spinner while the next page loads, or its error with Try Again.
struct PageFooter: View {
    let loading: Bool
    let error: APIError?
    let retry: @MainActor () async -> Void

    var body: some View {
        if loading {
            Spinner()
        } else if let error {
            HStack {
                Text(error.userMessage).font(.footnote).foregroundStyle(.secondary)
                Spacer()
                Button("Try Again") { Task { await retry() } }
                    .buttonStyle(.borderless)
                    .font(.footnote)
            }
            .listRowSeparator(.hidden)
        }
    }
}

/// Rules that fired, newest first; view only (Tracearr's API can't acknowledge them).
private struct ViolationsList<Header: View>: View {
    let model: ViolationsModel
    let server: TracearrServer
    @ViewBuilder let header: () -> Header

    var body: some View {
        List {
            header()
            switch model.state {
            case .idle, .loading(.none): Spinner()
            case let .failed(error, .none): ListState(error: error, emptyTitle: "", emptyImage: "", retry: model.loadFirst)
            default:
                if model.items.isEmpty {
                    ListState(error: nil, emptyTitle: "No Violations", emptyImage: "checkmark.shield", retry: model.loadFirst)
                }
                ForEach(model.items) { violation in
                    NavigationLink {
                        ViolationScreen(violation: violation, server: server)
                    } label: {
                        ViolationRow(violation: violation)
                    }
                    .onAppear { if violation.id == model.items.last?.id { Task { await model.loadMore() } } }
                }
                PageFooter(loading: model.loadingMore, error: model.pageError, retry: model.loadMore)
            }
        }
        .listStyle(.plain)
        .safeAreaInset(edge: .top, spacing: 0) {
            if case let .failed(error, .some) = model.state { ErrorBanner(message: error.userMessage) }
        }
        .refreshable { await model.loadFirst() }
        .task { if case .idle = model.state { await model.loadFirst() } }
    }
}

extension TracearrSeverity {
    var color: Color {
        switch self {
        case .high: .red
        case .warning: .orange
        case .low: .secondary
        }
    }

    var title: String {
        switch self {
        case .high: "High"
        case .warning: "Warning"
        case .low: "Low"
        }
    }
}

private struct ViolationRow: View {
    let violation: TracearrViolation

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Circle()
                .fill(violation.severity.color)
                .frame(width: 8, height: 8)
                .accessibilityLabel(violation.severity.title)
            VStack(alignment: .leading, spacing: 2) {
                Text(violation.ruleName).font(.body).lineLimit(1)
                Text(line).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var line: String {
        var parts = [violation.username, violation.createdAt.formatted(.relative(presentation: .named))]
        if violation.acknowledgedAt != nil { parts.append("Acknowledged") }
        return parts.joined(separator: " · ")
    }
}

/// One violation: what fired, for whom, and the actions the rule ran.
private struct ViolationScreen: View {
    let violation: TracearrViolation
    let server: TracearrServer

    @State private var detail: Loadable<TracearrViolation> = .idle

    var body: some View {
        List {
            Section {
                LabeledContent("Rule", value: violation.ruleName)
                LabeledContent("Severity") {
                    HStack(spacing: 8) {
                        Circle().fill(violation.severity.color).frame(width: 8, height: 8)
                        Text(violation.severity.title)
                    }
                }
                LabeledContent("User", value: violation.username)
                if !violation.serverName.isEmpty { LabeledContent("Media Server", value: violation.serverName) }
                LabeledContent("When", value: violation.createdAt.formatted(date: .abbreviated, time: .shortened))
                if let acknowledged = violation.acknowledgedAt {
                    LabeledContent("Acknowledged", value: acknowledged.formatted(date: .abbreviated, time: .shortened))
                }
                if let title = violation.mediaTitle { LabeledContent("Playing", value: title) }
                if let ip = violation.ipAddress {
                    LabeledContent("IP Address", value: ip)
                        .contextMenu { Button("Copy IP Address", systemImage: "doc.on.doc") { UIPasteboard.general.string = ip } }
                }
            }
            Section("Actions") {
                switch detail {
                case .idle, .loading(.none):
                    ProgressView().frame(maxWidth: .infinity)
                case let .failed(error, _):
                    HStack {
                        Text(error.userMessage).font(.footnote).foregroundStyle(.secondary)
                        Spacer()
                        Button("Try Again") { Task { await load() } }
                            .buttonStyle(.borderless)
                            .font(.footnote)
                    }
                case let .loading(.some(value)), let .loaded(value):
                    if value.actions.isEmpty {
                        Text("No actions ran.").foregroundStyle(.secondary)
                    }
                    ForEach(Array(value.actions.enumerated()), id: \.offset) { _, action in
                        ActionRow(action: action)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(violation.ruleName)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { if case .idle = detail { await load() } }
    }

    private func load() async {
        let previous = detail.value
        detail = .loading(previous: previous)
        do throws(APIError) {
            detail = .loaded(try await server.client.violation(id: violation.id))
        } catch {
            detail = error == .cancelled ? .restoring(previous) : .failed(error, previous: previous)
        }
    }
}

private struct ActionRow: View {
    let action: TracearrViolationAction

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(color)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(action.title)
                if let detail {
                    Text(detail).font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        if action.skipped { return "minus.circle.fill" }
        return action.success ? "checkmark.circle.fill" : "xmark.octagon.fill"
    }

    private var color: Color {
        if action.skipped { return .secondary }
        return action.success ? .green : .red
    }

    private var detail: String? {
        if action.skipped { return action.skipReason.map { "Skipped: \($0)" } ?? "Skipped" }
        return action.errorMessage
    }
}
