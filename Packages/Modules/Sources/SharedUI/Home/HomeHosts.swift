import Core
import Observation
import SwiftUI

/// Upcoming's releases, loaded by Home (not the card), so they survive the card being rebuilt
/// when the page switches between the card list and the one-machine screen.
@MainActor
@Observable
final class UpcomingHost {
    private(set) var events: [CalendarEvent]?
    /// The first load failed for every source: the card hides rather than showing placeholders.
    private(set) var neverLoaded = false

    func load(environment: AppEnvironment, failures: HomeFailures, calendar: Calendar = .current) async {
        let sources = environment.enabledInstances().compactMap { instance in
            environment.registry.module(for: instance.kindID)?.calendarSource(for: instance, context: environment.context)
        }
        let now = Date.now
        let result = await CalendarAggregator.load(sources: sources, range: UpcomingPick.range(now: now, calendar: calendar), calendar: calendar)
        guard !Task.isCancelled else { return }
        failures.report("upcoming", sources: result.failures)
        if !sources.isEmpty, result.failures.count == sources.count {
            // Keep what was shown; with nothing shown yet, hide the card.
            if events == nil { neverLoaded = true }
        } else {
            events = UpcomingPick.pick(result.days, now: now, calendar: calendar)
            neverLoaded = false
        }
    }
}

/// The queue at a glance, polled by Home every 5 seconds while it shows; also feeds the
/// Activity tab's badge, whether or not the Downloading card is shown.
@MainActor
@Observable
final class QueueHost {
    private(set) var glance: QueueGlance?

    func load(environment: AppEnvironment, failures: HomeFailures, downloadingCount: Binding<Int>) async {
        let sources = environment.enabledInstances().compactMap { instance in
            environment.registry.module(for: instance.kindID)?.activitySource(for: instance, context: environment.context)
        }
        guard !sources.isEmpty else {
            glance = nil
            failures.report("downloading", [])
            return
        }
        let result = await ActivityAggregator.load(sources: sources)
        guard !Task.isCancelled else { return }
        failures.report("downloading", sources: result.failures)
        // Every server failing keeps the last answer instead of emptying the card.
        guard result.failures.count < sources.count else { return }
        let next = QueueGlance(items: result.items)
        if next != glance { glance = next }
        downloadingCount.wrappedValue = next.downloading
    }
}

/// Recently Added's imports, loaded by Home like Upcoming: the first page of each server's
/// Imported history, folded to one entry per title (`RecentPick`).
@MainActor
@Observable
final class RecentHost {
    private(set) var entries: [RecentEntry]?
    private(set) var neverLoaded = false

    func load(environment: AppEnvironment, failures: HomeFailures) async {
        let sources = environment.enabledInstances().compactMap { instance in
            environment.registry.module(for: instance.kindID)?.historySource(for: instance, context: environment.context)
        }
        let results = await withTaskGroup(of: (ServiceInstance, Result<[HistoryItem], APIError>).self) { group in
            for source in sources {
                group.addTask {
                    do throws(APIError) {
                        let page = try await source.history(page: 1, pageSize: RecentPick.pageSize, filter: .imported)
                        return (source.instance, .success(page.items))
                    } catch {
                        return (source.instance, .failure(error))
                    }
                }
            }
            var all: [(ServiceInstance, Result<[HistoryItem], APIError>)] = []
            for await result in group { all.append(result) }
            return all
        }
        guard !Task.isCancelled else { return }
        let failed = results.compactMap { instance, result -> SourceFailure? in
            guard case let .failure(error) = result else { return nil }
            return SourceFailure(instance: instance, error: error)
        }
        failures.report("recentlyAdded", sources: failed.sorted { $0.instance.name < $1.instance.name })
        if !sources.isEmpty, failed.count == sources.count {
            if entries == nil { neverLoaded = true }
        } else {
            let items = results.flatMap { _, result in (try? result.get()) ?? [] }
            entries = RecentPick.pick(items, now: .now)
            neverLoaded = false
        }
    }
}
