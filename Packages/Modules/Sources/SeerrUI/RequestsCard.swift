import Core
import SeerrCore
import SharedUI
import SwiftUI

/// Home's pending requests, shared by the card and its driver: the driver loads while Home
/// shows, the card draws.
@MainActor
@Observable
final class SeerrHomeStore {
    static let shared = SeerrHomeStore()

    private(set) var pending: SeerrRequestsModel?
    @ObservationIgnored private var key: [InstanceLoadKey] = []

    func pending(for key: [InstanceLoadKey], servers: @autoclosure () -> [SeerrServer]) -> SeerrRequestsModel {
        if let pending, key == self.key { return pending }
        let model = SeerrRequestsModel(servers: servers(), filter: .pending, pageSize: RequestsCard.shown)
        pending = model
        self.key = key
        return model
    }
}

private struct PollKey: Hashable {
    let servers: [InstanceLoadKey]
    let running: Bool
}

/// Loads the pending requests when Home shows and every 60 seconds while it does.
struct RequestsCardDriver: View {
    let instances: [ServiceInstance]
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.homeRegisterRefresh) private var registerRefresh
    @Environment(\.homeReportFailures) private var reportFailures

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .task(id: PollKey(servers: environment.seerrKey(instances), running: scenePhase == .active)) {
                let model = SeerrHomeStore.shared.pending(for: environment.seerrKey(instances), servers: environment.seerrServers(instances))
                let report = reportFailures
                registerRefresh(SeerrModule.cardID) {
                    await model.load()
                    report(SeerrModule.cardID, model.failures)
                }
                guard scenePhase == .active else { return }
                while !Task.isCancelled {
                    await model.load()
                    if Task.isCancelled { return }
                    report(SeerrModule.cardID, model.failures)
                    try? await Task.sleep(for: .seconds(60))
                }
            }
    }
}

/// Up to three pending requests with Decline and Approve on each, and how many more wait.
/// Hidden while nothing is pending.
struct RequestsCard: View {
    let instances: [ServiceInstance]
    static let shown = 3

    @Environment(\.homePush) private var push
    private var store: SeerrHomeStore { .shared }

    var body: some View {
        // No view at all while nothing is pending, as Now Playing and Downloading do; the
        // driver does the loading. An empty, zero-height card in Home's lazy stack made the
        // Machines card above it vanish.
        if let model = store.pending, let rows = model.state.value, !rows.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HomeSectionHeaderLink(title: "Requests") {
                    push(HomeRoute(card: SeerrModule.cardID, screen: SeerrModule.requestsScreen))
                }
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(rows.prefix(Self.shown).enumerated()), id: \.element.id) { index, row in
                        if index > 0 { Divider().padding(.leading) }
                        RequestRowView(row: row, model: model, showsServer: instances.count > 1) { id in
                            push(HomeRoute(card: SeerrModule.cardID, screen: SeerrModule.titleScreen(server: row.server.id, id: id)))
                        }
                        .padding(.horizontal)
                        .padding(.vertical, 12)
                    }
                    let more = model.pendingTotal - min(rows.count, Self.shown)
                    if more > 0 {
                        Divider().padding(.leading)
                        Button {
                            push(HomeRoute(card: SeerrModule.cardID, screen: SeerrModule.requestsScreen))
                        } label: {
                            Text("and \(more) more waiting")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal)
                                .padding(.vertical, 12)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .foyerCard()
            }
        }
    }
}

/// A card title with See All, as Home's other cards have.
struct HomeSectionHeaderLink: View {
    let title: String
    let seeAll: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.headline)
            Spacer()
            Button("See All", action: seeAll)
                .buttonStyle(.borderless)
                .font(.subheadline)
        }
    }
}
