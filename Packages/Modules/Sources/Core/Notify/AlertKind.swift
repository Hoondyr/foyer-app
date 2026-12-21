import Foundation

/// A kind of notification, each with its own switch in Settings › Notifications.
public struct AlertKind: Hashable, Sendable, Identifiable {
    public let id: String
    public let title: String
    /// One line under the switch, when the title needs it.
    public let footer: String?
    public let defaultOn: Bool
    /// The word for several at once in one notification ("5 imported").
    public let verb: String

    public init(id: String, title: String, footer: String? = nil, defaultOn: Bool = true, verb: String = "new") {
        self.id = id
        self.title = title
        self.footer = footer
        self.defaultOn = defaultOn
        self.verb = verb
    }

    public static let downloadImported = AlertKind(id: "downloadImported", title: "Download Imported", verb: "imported")
    public static let downloadFailed = AlertKind(id: "downloadFailed", title: "Download Failed", footer: "Also when a download needs attention.", verb: "failed")
    public static let downloadStarted = AlertKind(id: "downloadStarted", title: "Download Started", defaultOn: false, verb: "started")
    public static let machineStatus = AlertKind(id: "machineStatus", title: "Machine Offline or Back")
    public static let healthWarning = AlertKind(id: "healthWarning", title: "Health Warning")

    /// The notifications every Foyer has, in Settings order. Modules add their own through feeds.
    public static let builtIn: [AlertKind] = [.downloadImported, .downloadFailed, .downloadStarted, .machineStatus, .healthWarning]

}

/// The tab a notification opens.
public enum AlertRoute: String, Sendable, Codable {
    case activity, home

    public var url: URL { URL(string: "foyer://\(rawValue)")! }

    public init?(url: URL) {
        guard url.scheme == "foyer", let host = url.host() else { return nil }
        self.init(rawValue: host)
    }
}

/// One thing a notification could be about. `id` stays the same for the same thing on every check.
public struct AlertItem: Hashable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let body: String
    public let route: AlertRoute
    /// Items with the same group found in one check become one notification (a series'
    /// episodes imported together), and iOS stacks notifications of one group together.
    public let group: String?
    /// The item's part in a grouped notification ("S01E05").
    public let short: String?

    public init(id: String, title: String, body: String, route: AlertRoute, group: String? = nil, short: String? = nil) {
        self.id = id
        self.title = title
        self.body = body
        self.route = route
        self.group = group
        self.short = short
    }
}

public enum AlertGrouping {
    /// Folds items of the same group into one, in the order they came: the group's title, and
    /// "5 imported · S01E01, S01E02, S01E03 and 2 more". Items without a group stay as they are.
    public static func merge(_ items: [AlertItem], verb: String) -> [AlertItem] {
        var order: [String] = []
        var byGroup: [String: [AlertItem]] = [:]
        for item in items {
            let key = item.group.map { "g|\($0)" } ?? "i|\(item.id)"
            if byGroup[key] == nil { order.append(key) }
            byGroup[key, default: []].append(item)
        }
        return order.compactMap { key in
            guard let members = byGroup[key], let first = members.first else { return nil }
            guard members.count > 1 else { return first }
            let shorts = members.compactMap(\.short)
            var body = "\(members.count) \(verb)"
            if !shorts.isEmpty {
                let shown = shorts.prefix(3).joined(separator: ", ")
                body += " · " + shown + (shorts.count > 3 ? " and \(shorts.count - 3) more" : "")
            }
            return AlertItem(id: "\(first.id)+\(members.count)", title: first.title, body: body,
                             route: first.route, group: first.group, short: nil)
        }
    }

    /// "S01E05 · Part 5" → "S01E05".
    public static func short(_ line: String?) -> String? {
        guard let line, let part = line.components(separatedBy: " · ").first, !part.isEmpty else { return nil }
        return part
    }
}

/// Which notification kinds are on, in UserDefaults (`alerts.on.<id>`).
public struct AlertSettings: @unchecked Sendable {
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private func key(_ kind: AlertKind) -> String { "alerts.on.\(kind.id)" }

    public func isOn(_ kind: AlertKind) -> Bool {
        defaults.object(forKey: key(kind)) as? Bool ?? kind.defaultOn
    }

    /// Turning a kind on forgets what it saw, so its next check learns again instead of
    /// notifying about everything that happened while it was off.
    public func set(_ kind: AlertKind, on: Bool, seen: SeenStore) {
        if on, !isOn(kind) { seen.forget(prefix: kind.id) }
        defaults.set(on, forKey: key(kind))
    }
}
