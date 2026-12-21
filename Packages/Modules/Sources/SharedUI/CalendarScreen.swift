import Core
import SwiftUI

/// Upcoming releases from every enabled service, as an agenda grouped by day.
public struct CalendarScreen: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var days: [CalendarDay] = []
    @State private var failures: [SourceFailure] = []
    @State private var hasLoaded = false
    @State private var daysAhead = 30
    @State private var hiddenInstances: Set<UUID> = []
    @State private var isLoadingMore = false

    public init() {}

    private var calendar: Calendar { .current }

    private var range: DateInterval {
        let today = calendar.startOfDay(for: .now)
        let start = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        let end = calendar.date(byAdding: .day, value: daysAhead, to: today) ?? today
        return DateInterval(start: start, end: end)
    }

    private var visibleDays: [CalendarDay] {
        days.compactMap { day in
            let events = day.events.filter { !hiddenInstances.contains($0.instanceID) }
            return events.isEmpty ? nil : CalendarDay(id: day.id, events: events)
        }
    }

    public var body: some View {
        ScrollViewReader { proxy in
            List {
                if !failures.isEmpty {
                    FailureBanner(failures: failures)
                        .listRowInsets(EdgeInsets())
                }
                ForEach(visibleDays) { day in
                    Section {
                        ForEach(day.events) { event in
                            if let destination = destination(for: event) {
                                NavigationLink(value: destination) { CalendarEventRow(event: event) }
                            } else {
                                CalendarEventRow(event: event)
                            }
                        }
                    } header: {
                        Text(title(for: day.id))
                    }
                    .id(day.id)
                }
                if hasLoaded, !visibleDays.isEmpty, CalendarPaging.next(after: daysAhead) != nil {
                    // Reaching the end loads the next 30 days on its own.
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                        .onAppear { Task { await loadMore() } }
                }
            }
            .overlay {
                if !hasLoaded {
                    ProgressView()
                } else if visibleDays.isEmpty {
                    ContentUnavailableView(
                        "Nothing Coming Up",
                        systemImage: "calendar",
                        description: Text(environment.enabledInstances().isEmpty
                                          ? "Add a server in Settings."
                                          : "No releases in the next \(daysAhead) days.")
                    )
                }
            }
            .refreshable { await load() }
            .task(id: reloadKey) {
                let firstLoad = !hasLoaded
                await load()
                if firstLoad, let today = visibleDays.first(where: { $0.id >= calendar.startOfDay(for: .now) }) {
                    proxy.scrollTo(today.id, anchor: .top)
                }
            }
        }
        .navigationTitle("Calendar")
        .navigationDestination(for: CalendarDestination.self) { destination in
            if let instance = environment.instances.instances.first(where: { $0.id == destination.instanceID }),
               let view = environment.registry.module(for: destination.kindID)?
                .detailView(mediaID: destination.mediaID, instance: instance, context: environment.context) {
                view
            } else {
                ContentUnavailableView("Not Available", systemImage: "questionmark.circle")
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu("Filter", systemImage: hiddenInstances.isEmpty
                     ? "line.3.horizontal.decrease.circle"
                     : "line.3.horizontal.decrease.circle.fill") {
                    ForEach(environment.enabledInstances()) { instance in
                        Toggle(instance.name, isOn: Binding(
                            get: { !hiddenInstances.contains(instance.id) },
                            set: { visible in
                                if visible { hiddenInstances.remove(instance.id) } else { hiddenInstances.insert(instance.id) }
                            }
                        ))
                    }
                }
            }
        }
    }

    private func destination(for event: CalendarEvent) -> CalendarDestination? {
        guard let mediaID = event.mediaID else { return nil }
        return CalendarDestination(kindID: event.kindID, instanceID: event.instanceID, mediaID: mediaID)
    }

    private func loadMore() async {
        guard !isLoadingMore, let next = CalendarPaging.next(after: daysAhead) else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        // Keep going past empty months so the end of the list always moves.
        let before = days.count
        var target: Int? = next
        while let window = target, days.count == before {
            daysAhead = window
            await load()
            if Task.isCancelled { return }
            target = CalendarPaging.next(after: daysAhead)
        }
    }

    /// Reload when servers are added, removed, toggled or given a new key.
    private var reloadKey: [InstanceLoadKey] {
        environment.enabledInstances().map { InstanceLoadKey(instance: $0, revision: environment.instances.revision, route: environment.routeRevision(for: $0.id)) }
    }

    private func load() async {
        let sources = environment.enabledInstances().compactMap { instance in
            environment.registry.module(for: instance.kindID)?.calendarSource(for: instance, context: environment.context)
        }
        let result = await CalendarAggregator.load(sources: sources, range: range, calendar: calendar)
        // A cancelled load (view gone, key changed) must not replace what is shown.
        guard !Task.isCancelled else { return }
        days = result.days
        failures = result.failures
        hasLoaded = true
    }

    private func title(for day: Date) -> String {
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInTomorrow(day) { return "Tomorrow" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide).month(.wide).day())
    }
}

private struct CalendarEventRow: View {
    let event: CalendarEvent

    var body: some View {
        HStack(spacing: 12) {
            PosterView(source: event.poster, width: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(event.title).font(.headline).lineLimit(1)
                if let subtitle = event.subtitle {
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                HStack(spacing: 6) {
                    if !event.isAllDay {
                        Text(event.date, format: .dateTime.hour().minute())
                    }
                    if let detail = event.detail {
                        if !event.isAllDay { Text("·") }
                        Text(detail).lineLimit(1)
                    }
                }
                .font(.caption)
                .foregroundStyle(.tertiary)
            }
            Spacer(minLength: 0)
            if event.hasFile {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .accessibilityLabel("Downloaded")
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Lists services that failed to load, without hiding what did load.
struct FailureBanner: View {
    let failures: [SourceFailure]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(failures, id: \.instance.id) { failure in
                Label("\(failure.instance.name): \(failure.error.userMessage)", systemImage: "xmark.octagon.fill")
            }
        }
        .font(.footnote.weight(.medium))
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.orange.gradient)
    }
}

/// Where a calendar entry leads: its series or movie on its own server.
struct CalendarDestination: Hashable {
    let kindID: String
    let instanceID: UUID
    let mediaID: Int
}
