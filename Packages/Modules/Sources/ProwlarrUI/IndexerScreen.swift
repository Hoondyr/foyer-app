import Core
import LibraryManagerCore
import ProwlarrCore
import SharedUI
import SwiftUI

/// One indexer: its facts, its stats and its latest history, with its actions in More.
struct IndexerScreen: View {
    let id: ServedID
    let model: IndexerListModel
    let connections: ProwlarrConnections

    @Environment(FeedbackCenter.self) private var feedback
    @Environment(\.dismiss) private var dismiss
    @State private var stats: Loadable<IndexerStatistic?> = .idle
    @State private var history: Loadable<[ProwlarrHistoryRecord]> = .idle
    @State private var deleting: ServedID?

    private static let historyLimit = 20

    var body: some View {
        Group {
            if let row = model.row(id) {
                list(row)
            } else {
                ContentUnavailableView("Indexer Removed", systemImage: "magnifyingglass.circle")
            }
        }
        .navigationTitle(model.row(id)?.item.name ?? "Indexer")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        guard let client = connections.client(for: id.server) else { return }
        stats = .loading(previous: stats.value)
        history = .loading(previous: history.value)
        do throws(APIError) {
            let all = try await client.stats()
            stats = .loaded(all.indexers.first { $0.indexerId == id.item })
        } catch {
            stats = error == .cancelled ? .restoring(stats.value) : .failed(error, previous: stats.value)
        }
        do throws(APIError) {
            history = .loaded(try await client.indexerHistory(indexerID: id.item, limit: Self.historyLimit))
        } catch {
            history = error == .cancelled ? .restoring(history.value) : .failed(error, previous: history.value)
        }
    }

    private func list(_ row: Served<ProwlarrIndexer>) -> some View {
        List {
            Section {
                IndexerRow(row: row, state: model.state(of: row), showsServer: connections.servers.count > 1)
                fact("Protocol", row.item.protocol.title)
                fact("Privacy", row.item.privacy.title)
                fact("Priority", "\(row.item.priority)")
                if let language = row.item.language { fact("Language", language) }
                if let added = row.item.added { fact("Added", added.formatted(date: .abbreviated, time: .omitted)) }
                if !row.item.categories.isEmpty {
                    fact("Categories", row.item.categories.compactMap(\.name).joined(separator: ", "))
                }
            }
            statsSection
            historySection
        }
        .listStyle(.insetGrouped)
        .refreshable {
            await model.load()
            await load()
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                MoreMenu {
                    IndexerActions(row: row, model: model, base: connections.bases[row.server.id], deleting: $deleting)
                }
                .confirmationDialog("Delete \(row.item.name)?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                    titleVisibility: .visible) {
                    Button("Delete", role: .destructive) {
                        Task {
                            await IndexerActions.delete(row, model: model, feedback: feedback)
                            if model.row(id) == nil { dismiss() }
                        }
                    }
                } message: {
                    Text("Prowlarr stops using it and removes it from the apps it syncs to.")
                }
            }
        }
    }

    @ViewBuilder private var statsSection: some View {
        Section("Stats") {
            switch stats {
            case .idle, .loading(.none):
                ProgressView().frame(maxWidth: .infinity)
            case let .failed(error, .none):
                Text(error.userMessage).font(.footnote).foregroundStyle(.secondary)
            default:
                if let stat = stats.value.flatMap({ $0 }) {
                    fact("Queries", "\(stat.numberOfQueries)")
                    fact("Grabs", "\(stat.numberOfGrabs)")
                    fact("RSS Queries", "\(stat.numberOfRssQueries)")
                    fact("Failures", "\(stat.failures)")
                    fact("Average Response", "\(stat.averageResponseTime) ms")
                } else {
                    Text("No queries yet").foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder private var historySection: some View {
        Section("Recent History") {
            switch history {
            case .idle, .loading(.none):
                ProgressView().frame(maxWidth: .infinity)
            case let .failed(error, .none):
                Text(error.userMessage).font(.footnote).foregroundStyle(.secondary)
            default:
                let records = history.value ?? []
                if records.isEmpty {
                    Text("No history yet").foregroundStyle(.secondary)
                } else {
                    ForEach(records) { record in
                        HistoryRecordRow(record: record, indexerName: nil, serverName: nil)
                    }
                }
            }
        }
    }

    private func fact(_ label: String, _ value: String) -> some View {
        LabeledContent(label) { Text(value).monospacedDigit() }
    }
}
