import Core
import LibraryManagerCore
import ProwlarrCore
import SharedUI
import SwiftUI

/// Home's glance at Prowlarr: how many indexers work and which fail. Tapping it opens the
/// Prowlarr screen; Search in the header opens the search straight away.
struct IndexersCard: View {
    let instances: [ServiceInstance]
    let context: ServiceContext

    @Environment(AppEnvironment.self) private var environment
    @Environment(FeedbackCenter.self) private var feedback
    @Environment(\.homeRegisterRefresh) private var registerRefresh
    @Environment(\.homeReportFailures) private var reportFailures
    @Environment(\.homePush) private var push
    @State private var connections = ProwlarrConnections()
    @State private var model: IndexerListModel?
    @State private var loadedFor: [InstanceLoadKey]?
    @State private var loadedAt: Date?

    static let cardID = "prowlarr.indexers"
    private static let shownFailures = 3
    /// Coming back to Home reloads when the last answer is older than this, so changes made on
    /// the Prowlarr screen show; scrolling the card back into view doesn't ask again.
    private static let freshFor: TimeInterval = 5

    private var loadKey: [InstanceLoadKey] {
        instances.map { InstanceLoadKey(instance: $0, revision: environment.instances.revision, route: environment.routeRevision(for: $0.id)) }
    }

    var body: some View {
        // A VStack, not a Group: with nothing to show a Group has no view for `.task` to run on.
        VStack(alignment: .leading, spacing: 0) {
            // Hidden until the first answer; keeps the last answer when a reload fails.
            if let model, let rows = model.state.value {
                VStack(alignment: .leading, spacing: 8) {
                    header
                    Button {
                        push(HomeRoute(card: Self.cardID, screen: ProwlarrModule.screen))
                    } label: {
                        summary(model.summary, rows: rows)
                    }
                    .buttonStyle(.plain)
                    .contextMenu { menu(model) }
                }
            }
        }
        .task(id: loadKey) {
            registerRefresh(Self.cardID) { await reload() }
            if loadedFor != loadKey { await reload() }
        }
        .onAppear {
            if loadedFor == loadKey, isStale { Task { await reload() } }
        }
    }

    private var isStale: Bool {
        guard let loadedAt else { return true }
        return Date.now.timeIntervalSince(loadedAt) > Self.freshFor
    }

    /// Opens the servers again (the address may have changed to the fallback) and loads a new
    /// list, which replaces the shown one only once it answers.
    private func reload() async {
        let key = loadKey
        loadedAt = .now
        let opened = await ProwlarrConnections.open(instances, context: context)
        if Task.isCancelled { return }
        guard !opened.servers.isEmpty else {
            connections.failures = opened.failures
            reportFailures(Self.cardID, opened.failures)
            return
        }
        let fresh = IndexerListModel(servers: opened.servers)
        await fresh.load()
        if Task.isCancelled { return }
        var failures = opened.failures + fresh.failures
        if case let .failed(error, _) = fresh.state {
            failures += opened.servers.map { ServerFailure(server: $0.tag, error: error) }
        } else {
            connections = opened
            model = fresh
            loadedFor = key
        }
        reportFailures(Self.cardID, failures)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Indexers").font(.headline)
            Spacer()
            Button("Search", systemImage: "magnifyingglass") {
                push(HomeRoute(card: Self.cardID, screen: ProwlarrModule.searchScreen))
            }
            .buttonStyle(.borderless)
            .font(.subheadline)
        }
    }

    private func summary(_ summary: IndexerHealthSummary, rows: [Served<ProwlarrIndexer>]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if rows.isEmpty {
                    Text("No indexers yet").font(.subheadline).foregroundStyle(.secondary)
                } else {
                    Text("\(summary.working) of \(summary.enabled)").font(.title2.bold()).monospacedDigit()
                    Text("working").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding()
            ForEach(summary.failing.prefix(Self.shownFailures)) { row in
                Divider().padding(.leading)
                failingRow(row)
            }
            if summary.failing.count > Self.shownFailures {
                Divider().padding(.leading)
                Text("and \(summary.failing.count - Self.shownFailures) more")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)
                    .padding(.vertical, 12)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .foyerCard()
        .contentShape(.rect)
    }

    private func failingRow(_ row: Served<ProwlarrIndexer>) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.item.name)
                if instances.count > 1 {
                    Text(row.server.name).font(.footnote).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if let line = IndexerState.of(row.item, now: .now).line(now: .now) {
                Text(line).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 12)
    }

    @ViewBuilder private func menu(_ model: IndexerListModel) -> some View {
        Button("Search", systemImage: "magnifyingglass") {
            push(HomeRoute(card: Self.cardID, screen: ProwlarrModule.searchScreen))
        }
        Button("Test All Indexers", systemImage: "testtube.2") {
            Task { await ProwlarrActions(feedback: feedback).testAll(model) }
        }
        Button("Sync App Indexers", systemImage: "arrow.triangle.2.circlepath") {
            Task { await ProwlarrActions(feedback: feedback).syncApps(connections.servers) }
        }
        ForEach(connections.servers, id: \.tag.id) { server in
            WebPageLink(title: connections.servers.count > 1 ? "Open \(server.tag.name)" : "Open in Web UI", base: connections.bases[server.tag.id])
        }
    }
}
