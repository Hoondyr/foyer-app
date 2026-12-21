import Core
import SharedUI
import SwiftUI
import TracearrCore

/// Home's Tracearr models, shared by each card and its driver: the driver loads them while
/// Home shows, the card draws them.
@MainActor
@Observable
final class TracearrHomeStore {
    static let shared = TracearrHomeStore()

    private(set) var nowPlaying: NowPlayingModel?
    private(set) var today: TodayModel?
    @ObservationIgnored private var nowPlayingKey: [InstanceLoadKey] = []
    @ObservationIgnored private var todayKey: [InstanceLoadKey] = []

    func nowPlaying(for key: [InstanceLoadKey], servers: @autoclosure () -> [TracearrServer]) -> NowPlayingModel {
        if let nowPlaying, key == nowPlayingKey { return nowPlaying }
        let model = NowPlayingModel(servers: servers())
        nowPlaying = model
        nowPlayingKey = key
        return model
    }

    func today(for key: [InstanceLoadKey], servers: @autoclosure () -> [TracearrServer]) -> TodayModel {
        if let today, key == todayKey { return today }
        let model = TodayModel(servers: servers())
        today = model
        todayKey = key
        return model
    }
}

private struct PollKey: Hashable {
    let servers: [InstanceLoadKey]
    let running: Bool
}

/// Polls what's playing every 10 seconds while Home shows and the app is active.
struct NowPlayingDriver: View {
    let instances: [ServiceInstance]
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.homeRegisterRefresh) private var registerRefresh
    @Environment(\.homeReportFailures) private var reportFailures

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .task(id: PollKey(servers: environment.tracearrKey(instances), running: scenePhase == .active)) {
                let model = TracearrHomeStore.shared.nowPlaying(for: environment.tracearrKey(instances), servers: environment.tracearrServers(instances))
                let report = reportFailures
                registerRefresh("tracearr.nowPlaying") {
                    await model.load()
                    report("tracearr.nowPlaying", model.failures)
                }
                guard scenePhase == .active else { return }
                while !Task.isCancelled {
                    await model.load()
                    report("tracearr.nowPlaying", model.failures)
                    try? await Task.sleep(for: .seconds(10))
                }
            }
    }
}

/// Loads today's numbers on appear and every 60 seconds while Home shows.
struct TodayDriver: View {
    let instances: [ServiceInstance]
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.homeRegisterRefresh) private var registerRefresh
    @Environment(\.homeReportFailures) private var reportFailures

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .task(id: PollKey(servers: environment.tracearrKey(instances), running: scenePhase == .active)) {
                let model = TracearrHomeStore.shared.today(for: environment.tracearrKey(instances), servers: environment.tracearrServers(instances))
                let report = reportFailures
                registerRefresh("tracearr.today") {
                    await model.load()
                    report("tracearr.today", model.failures)
                }
                guard scenePhase == .active else { return }
                while !Task.isCancelled {
                    await model.load()
                    report("tracearr.today", model.failures)
                    try? await Task.sleep(for: .seconds(60))
                }
            }
    }
}

/// A card's title row, with See All opening the Media screen.
struct TracearrCardHeader: View {
    let title: String
    let cardID: String

    @Environment(\.homePush) private var push

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.headline)
            Spacer()
            Button("See All") { push(HomeRoute(card: cardID, screen: TracearrModule.mediaScreen)) }
                .buttonStyle(.borderless)
                .font(.subheadline)
        }
    }
}

/// What's playing on every Tracearr server; shown only while something plays. Up to three
/// rows, each opening that stream's screen.
struct NowPlayingCard: View {
    let instances: [ServiceInstance]
    private var store: TracearrHomeStore { .shared }
    @Environment(\.homePush) private var push

    var body: some View {
        if let model = store.nowPlaying, !model.rows.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                TracearrCardHeader(title: "Now Playing (\(model.rows.count))", cardID: TracearrModule.nowPlayingCard)
                VStack(spacing: 0) {
                    ForEach(Array(model.rows.prefix(3).enumerated()), id: \.element.id) { index, row in
                        if index > 0 { Divider().padding(.leading, 16) }
                        Button {
                            push(HomeRoute(card: TracearrModule.nowPlayingCard, screen: TracearrModule.streamScreen(row)))
                        } label: {
                            StreamRowView(row: row, showsServer: false)
                                .padding(.horizontal)
                                .padding(.vertical, 12)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .foyerCard()
            }
        }
    }
}

/// Today's plays, watch time, people and alerts, added up over every Tracearr server.
struct TodayCard: View {
    let instances: [ServiceInstance]
    private var store: TracearrHomeStore { .shared }
    @Environment(\.homePush) private var push

    var body: some View {
        if let today = store.today?.today {
            VStack(alignment: .leading, spacing: 12) {
                TracearrCardHeader(title: "Today", cardID: TracearrModule.todayCard)
                Button {
                    push(HomeRoute(card: TracearrModule.todayCard, screen: TracearrModule.mediaScreen))
                } label: {
                    TodayNumbers(today: today)
                        .padding()
                        .foyerCard()
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// The four numbers in a row; Alerts turns orange above zero.
struct TodayNumbers: View {
    let today: TracearrToday

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            number("Plays", today.todayPlays.formatted())
            number("Watch Time", TracearrFormat.hours(today.watchTimeHours))
            number("Users", today.activeUsersToday.formatted())
            number("Alerts", today.alertsLast24h.formatted(), tint: today.alertsLast24h > 0 ? .orange : nil)
        }
    }

    private func number(_ label: String, _ value: String, tint: Color? = nil) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.title2.bold())
                .monospacedDigit()
                .foregroundStyle(tint ?? .primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}
