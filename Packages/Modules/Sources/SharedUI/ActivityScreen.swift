import Core
import SwiftUI

/// Activity: the download queue or the history, chosen with a switch under the title.
public struct ActivityScreen: View {
    enum Segment: String, CaseIterable {
        case queue, history

        var title: String {
            switch self {
            case .queue: "Queue"
            case .history: "History"
            }
        }
    }

    /// What the history reloads on: the servers (as on the Calendar) and the filter.
    private struct HistoryKey: Equatable {
        let instances: [InstanceLoadKey]
        let filter: HistoryFilter
    }

    @Environment(AppEnvironment.self) private var environment
    @Binding private var downloadingCount: Int
    /// A built-in `Segment`'s raw value or a module's `ActivitySegment.id`.
    @AppStorage("activity.segment") private var saved = Segment.queue.rawValue
    @AppStorage("history.filter") private var filter = HistoryFilter.all
    @State private var feed: HistoryFeed?
    @State private var feedInstances: [InstanceLoadKey] = []

    public init(downloadingCount: Binding<Int> = .constant(0)) {
        _downloadingCount = downloadingCount
    }

    public var body: some View {
        // The switch is the first row of each list, so it moves with the large title
        // when pulling to refresh instead of staying pinned while the title slides under it.
        let extras = moduleSegments
        let segment = Self.resolve(saved, extras: extras)
        Group {
            if let extra = extras.first(where: { $0.id == segment }) {
                extra.content(AnyView(segmentPicker(extras)))
            } else if segment == Segment.history.rawValue {
                if let feed {
                    HistoryList(feed: feed, filter: filter) { segmentPicker(extras) }
                } else {
                    List { segmentPicker(extras) }
                        .listStyle(.plain)
                        .overlay { ProgressView() }
                }
            } else {
                QueueList(downloadingCount: $downloadingCount) { segmentPicker(extras) }
            }
        }
        .navigationTitle("Activity")
        .toolbar {
            if segment == Segment.history.rawValue {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Picker("Filter", selection: $filter) {
                            ForEach(HistoryFilter.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                    } label: {
                        Label("Filter", systemImage: filter == .all ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                    }
                }
            } else if let toolbar = extras.first(where: { $0.id == segment })?.toolbar {
                ToolbarItem(placement: .primaryAction) { toolbar }
            }
        }
        .task(id: segment == Segment.history.rawValue ? HistoryKey(instances: reloadKey, filter: filter) : nil) {
            guard segment == Segment.history.rawValue else { return }
            if feed == nil || feedInstances != reloadKey {
                feed = HistoryFeed(sources: historySources)
                feedInstances = reloadKey
            }
            guard let feed else { return }
            feed.filter = filter
            await feed.reload()
        }
    }

    /// The saved switch, or Queue when it names a module switch that's gone.
    static func resolve(_ saved: String, extras: [ActivitySegment]) -> String {
        if Segment(rawValue: saved) != nil || extras.contains(where: { $0.id == saved }) { return saved }
        return Segment.queue.rawValue
    }

    private var moduleSegments: [ActivitySegment] {
        environment.registry.activitySegments(instances: environment.enabledInstances(), context: environment.context)
    }

    private func segmentPicker(_ extras: [ActivitySegment]) -> some View {
        Picker("View", selection: Binding(get: { Self.resolve(saved, extras: extras) }, set: { saved = $0 })) {
            ForEach(Segment.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
            ForEach(extras) { Text($0.title).tag($0.id) }
        }
        .pickerStyle(.segmented)
        .listHeaderRow()
    }

    private var historySources: [any HistorySource] {
        environment.enabledInstances().compactMap { instance in
            environment.registry.module(for: instance.kindID)?.historySource(for: instance, context: environment.context)
        }
    }

    /// Reload when servers are added, removed, toggled, given a new key or switch URL.
    private var reloadKey: [InstanceLoadKey] {
        environment.enabledInstances().map {
            InstanceLoadKey(instance: $0, revision: environment.instances.revision, route: environment.routeRevision(for: $0.id))
        }
    }
}

/// Every service's download queue, refreshed every 5 seconds while on screen.
/// Actions live in each row's long-press menu.
struct QueueList<Header: View>: View {
    private struct PendingRemoval: Identifiable {
        let item: ActivityItem
        let blocklist: Bool
        var id: String { item.id }
    }

    @Environment(AppEnvironment.self) private var environment
    @Environment(FeedbackCenter.self) private var feedback
    @Binding private var downloadingCount: Int
    @State private var items: [ActivityItem] = []
    @State private var failures: [SourceFailure] = []
    @State private var hasLoaded = false
    @State private var pendingRemoval: PendingRemoval?
    /// A copy of the item, so the sheet stays open while the list refreshes underneath it.
    @State private var importing: ActivityItem?
    private let header: Header

    init(downloadingCount: Binding<Int>, @ViewBuilder header: () -> Header) {
        _downloadingCount = downloadingCount
        self.header = header()
    }

    var body: some View {
        List {
            header
            if !failures.isEmpty {
                FailureBanner(failures: failures)
                    .listRowInsets(EdgeInsets())
            }
            ForEach(items) { item in
                let canImport = importView(for: item) != nil
                ActivityRow(item: item, onManualImport: canImport ? { importing = item } : nil)
                    .contextMenu {
                        if canImport {
                            Button("Manual Import", systemImage: "tray.and.arrow.down") { importing = item }
                        }
                        Button("Remove", systemImage: "trash", role: .destructive) {
                            pendingRemoval = PendingRemoval(item: item, blocklist: false)
                        }
                        Button("Remove and Blocklist", systemImage: "hand.raised", role: .destructive) {
                            pendingRemoval = PendingRemoval(item: item, blocklist: true)
                        }
                    }
                    // Attached to the row so the confirmation points at this entry.
                    .confirmationDialog(
                        pendingRemoval?.blocklist == true ? "Remove and blocklist this download?" : "Remove this download?",
                        isPresented: Binding(
                            get: { pendingRemoval?.item.id == item.id },
                            set: { if !$0, pendingRemoval?.item.id == item.id { pendingRemoval = nil } }
                        ),
                        titleVisibility: .visible,
                        presenting: pendingRemoval
                    ) { pending in
                        Button(pending.blocklist ? "Remove and Blocklist" : "Remove", role: .destructive) {
                            Task { await remove(pending.item, blocklist: pending.blocklist) }
                        }
                    } message: { pending in
                        Text(pending.blocklist
                            ? "\(pending.item.title)\n\nIt is removed from the download client and won't be grabbed again."
                            : "\(pending.item.title)\n\nIt is removed from the download client.")
                    }
            }
        }
        .listStyle(.plain)
        .overlay {
            if !hasLoaded {
                ProgressView()
            } else if items.isEmpty {
                ContentUnavailableView("Nothing Downloading", systemImage: "arrow.down.circle")
                // Lets taps reach the switch at the top of the list.
                .allowsHitTesting(false)
            }
        }
        .animation(.default, value: items.map(\.id))
        .refreshable {
            // Like the web UI's Queue refresh: every server checks its download clients first.
            let sources = sources
            await withTaskGroup(of: Void.self) { group in
                for source in sources { group.addTask { await source.refreshFromDownloadClients() } }
            }
            await load()
        }
        .task {
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(5))
            }
        }
        .sheet(item: $importing) { item in
            importView(for: item)
        }
    }

    private var sources: [any ActivitySource] {
        environment.enabledInstances().compactMap { instance in
            environment.registry.module(for: instance.kindID)?.activitySource(for: instance, context: environment.context)
        }
    }

    private func importView(for item: ActivityItem) -> AnyView? {
        guard item.downloadID != nil,
              let instance = environment.enabledInstances().first(where: { $0.id == item.instanceID }),
              let module = environment.registry.module(for: item.kindID)
        else { return nil }
        return module.manualImportView(for: item, instance: instance, context: environment.context) {
            Task { await load() }
        }
    }

    private func load() async {
        let result = await ActivityAggregator.load(sources: sources)
        guard !Task.isCancelled else { return }
        items = result.items
        failures = result.failures
        hasLoaded = true
        downloadingCount = items.filter { $0.status == .downloading }.count
    }

    private func remove(_ item: ActivityItem, blocklist: Bool) async {
        guard let source = sources.first(where: { $0.instance.id == item.instanceID }) else { return }
        let removed = await feedback.run("Removing \(item.title)…", success: "Removed \(item.title)") { () async throws(APIError) in
            try await source.remove(itemID: item.id, blocklist: blocklist)
        }
        if removed {
            items.removeAll { $0.id == item.id }
            await load()
        }
    }
}

private struct ActivityRow: View {
    let item: ActivityItem
    let onManualImport: (() -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: item.status.symbol)
                .font(.title3)
                .foregroundStyle(item.status.color)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.headline)
                    .lineLimit(2)
                if let subtitle = item.subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if showsProgress {
                    ProgressView(value: item.progress)
                        .tint(item.status.color)
                        .padding(.vertical, 2)
                }
                statusLine
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                if let message = item.message {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .lineLimit(3)
                }
                if item.needsImportAction, let onManualImport {
                    Button("Manual Import", systemImage: "tray.and.arrow.down", action: onManualImport)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .padding(.top, 4)
                }
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .contain)
    }

    private var showsProgress: Bool {
        switch item.status {
        case .downloading, .paused, .queued: item.progress > 0
        default: false
        }
    }

    /// "Downloading · 1.2 GB of 4 GB · 12m left", built as one text so the separators stay even.
    private var statusLine: Text {
        var details = ""
        if item.sizeBytes > 0 {
            let done = Int64(Double(item.sizeBytes) * item.progress)
            let size = item.sizeBytes.formatted(.byteCount(style: .file))
            details += item.status == .downloading || item.status == .paused
                ? " · \(done.formatted(.byteCount(style: .file))) of \(size)"
                : " · \(size)"
        }
        if let timeLeft = item.timeLeft, item.status == .downloading {
            details += " · \(timeLeft.formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 2))) left"
        }
        return Text("\(Text(item.status.label).foregroundStyle(item.status.color))\(details)")
    }
}

extension ActivityStatus {
    public var label: String {
        switch self {
        case .downloading: "Downloading"
        case .queued: "Queued"
        case .paused: "Paused"
        case .importing: "Importing"
        case .completed: "Completed"
        case .warning: "Needs Attention"
        case .failed: "Failed"
        case .unknown: "Unknown"
        }
    }

    public var symbol: String {
        switch self {
        case .downloading: "arrow.down.circle.fill"
        case .queued: "clock.fill"
        case .paused: "pause.circle.fill"
        case .importing: "tray.and.arrow.down.fill"
        case .completed: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .failed: "xmark.octagon.fill"
        case .unknown: "questionmark.circle.fill"
        }
    }

    public var color: Color {
        switch self {
        // Sonarr and Radarr show downloads in purple.
        case .downloading: .purple
        case .queued, .paused, .unknown: .secondary
        case .importing, .completed: .green
        case .warning: .orange
        case .failed: .red
        }
    }
}
