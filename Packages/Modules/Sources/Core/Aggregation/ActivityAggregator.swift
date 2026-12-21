import Foundation

/// Loads every activity source concurrently and orders items for display:
/// by status rank, then shortest time left (unknown last), then title.
public enum ActivityAggregator {
    public static func load(sources: [any ActivitySource]) async -> (items: [ActivityItem], failures: [SourceFailure]) {
        var items: [ActivityItem] = []
        var failures: [SourceFailure] = []

        await withTaskGroup(of: Result<[ActivityItem], SourceFailure>.self) { group in
            for source in sources {
                group.addTask {
                    do throws(APIError) {
                        return .success(try await source.items())
                    } catch {
                        return .failure(SourceFailure(instance: source.instance, error: error))
                    }
                }
            }
            for await result in group {
                switch result {
                case let .success(batch): items += batch
                case let .failure(failure): failures.append(failure)
                }
            }
        }

        return (items.sorted(by: displayOrder), failures.sorted { $0.instance.name < $1.instance.name })
    }

    static func displayOrder(_ a: ActivityItem, _ b: ActivityItem) -> Bool {
        if a.status.sortRank != b.status.sortRank { return a.status.sortRank < b.status.sortRank }
        switch (a.timeLeft, b.timeLeft) {
        case let (x?, y?) where x != y: return x < y
        case (.some, nil): return true
        case (nil, .some): return false
        default: return a.title.localizedStandardCompare(b.title) == .orderedAscending
        }
    }
}
