import Foundation

/// Loads every calendar source concurrently and groups events by local day.
/// A failing source is reported in `failures` without hiding the others' events.
public enum CalendarAggregator {
    public static func load(
        sources: [any CalendarSource],
        range: DateInterval,
        calendar: Calendar
    ) async -> (days: [CalendarDay], failures: [SourceFailure]) {
        var events: [CalendarEvent] = []
        var failures: [SourceFailure] = []

        await withTaskGroup(of: Result<[CalendarEvent], SourceFailure>.self) { group in
            for source in sources {
                group.addTask {
                    do throws(APIError) {
                        return .success(try await source.events(in: range))
                    } catch {
                        return .failure(SourceFailure(instance: source.instance, error: error))
                    }
                }
            }
            for await result in group {
                switch result {
                case let .success(batch): events += batch
                case let .failure(failure): failures.append(failure)
                }
            }
        }

        let grouped = Dictionary(grouping: events) { calendar.startOfDay(for: $0.date) }
        let days = grouped
            .map { day, events in
                CalendarDay(id: day, events: events.sorted { ($0.date, $0.title) < ($1.date, $1.title) })
            }
            .sorted { $0.id < $1.id }
        return (days, failures.sorted { $0.instance.name < $1.instance.name })
    }
}

extension SourceFailure: Error {}
