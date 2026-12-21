import Foundation

/// One tile on Home's Recently Added row: a title's newest import, and how many distinct
/// episodes (or tracks) landed this week.
public struct RecentEntry: Identifiable, Hashable, Sendable {
    public let id: String
    public let item: HistoryItem
    public let count: Int

    /// "3 episodes" when several landed, otherwise the item's own line ("S01E05 · Title").
    public var subtitle: String? {
        guard count > 1 else { return item.episode }
        return "\(count) \(item.kindID == "lidarr" ? "tracks" : "episodes")"
    }
}

/// What Home's Recently Added row shows.
public enum RecentPick {
    public static let daysBack = 7
    public static let limit = 20
    /// How many history items each server is asked for.
    public static let pageSize = 50

    /// Imports from the last `daysBack` days, newest first, one entry per title per server.
    public static func pick(_ items: [HistoryItem], now: Date) -> [RecentEntry] {
        let since = now.addingTimeInterval(-Double(daysBack) * 86_400)
        let imports = items
            .filter { $0.event == .imported && $0.date >= since && $0.date <= now.addingTimeInterval(3_600) }
            .sorted { $0.date > $1.date }
        var order: [String] = []
        var newest: [String: HistoryItem] = [:]
        // Distinct episodes (or tracks), not import events: an upgrade imports the same
        // episode again.
        var parts: [String: Set<String>] = [:]
        for item in imports {
            let key = "\(item.instanceID.uuidString)|\(item.mediaID.map(String.init) ?? item.mediaTitle)"
            if newest[key] == nil {
                newest[key] = item
                order.append(key)
            }
            parts[key, default: []].insert(item.episode ?? "")
        }
        return order.prefix(limit).compactMap { key in
            newest[key].map { RecentEntry(id: key, item: $0, count: max(parts[key]?.count ?? 1, 1)) }
        }
    }

    /// "Today", "Yesterday", a short weekday within the week ("Thu"), then month and day ("Dec 12").
    public static func dayLabel(for date: Date, now: Date, calendar: Calendar) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        switch days {
        case ...0: return "Today"
        case 1: return "Yesterday"
        default:
            let style = Date.FormatStyle(locale: calendar.locale ?? .current, calendar: calendar, timeZone: calendar.timeZone)
            guard days >= 7 else { return date.formatted(style.weekday(.abbreviated)) }
            return "\(date.formatted(style.month(.abbreviated))) \(calendar.component(.day, from: date))"
        }
    }
}
