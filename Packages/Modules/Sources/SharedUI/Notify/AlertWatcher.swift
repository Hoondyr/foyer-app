import BackgroundTasks
import Core
import Foundation
import UIKit
import UserNotifications

/// Checks for things to notify about: every 60 seconds while Foyer is open,
/// and when iOS wakes it for background refresh. Without push, a notification can only come
/// from a check, so while Foyer is closed they can arrive hours late.
@MainActor
public final class AlertWatcher {
    public static let shared = AlertWatcher()
    public nonisolated static let refreshID = "io.github.hoondyr.foyer.refresh"
    /// How long after going to the background Foyer asks iOS to wake it again (iOS decides).
    public nonisolated static let refreshDelay: TimeInterval = 15 * 60

    public let settings = AlertSettings()
    public let seen = SeenStore()
    private weak var environment: AppEnvironment?
    private var isChecking = false

    /// Called in the app's `init`, so a background launch (no window yet) can still check.
    public func configure(_ environment: AppEnvironment) {
        self.environment = environment
    }

    /// Every kind in Settings › Notifications order: the built-in ones, then the modules'.
    public var kinds: [AlertKind] {
        AlertKind.builtIn + (environment?.registry.alertKinds ?? [])
    }

    /// Runs while Foyer is active.
    public func foregroundLoop() async {
        await requestPermissionIfNeeded()
        while !Task.isCancelled {
            await check()
            try? await Task.sleep(for: .seconds(60))
        }
    }

    /// One background refresh.
    public func backgroundPass() async {
        scheduleRefresh()
        await check()
    }

    public func scheduleRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: Self.refreshDelay)
        try? BGTaskScheduler.shared.submit(request)
    }

    /// Asks once, the first time any notification kind is on.
    public func requestPermissionIfNeeded() async {
        guard kinds.contains(where: settings.isOn) else { return }
        let center = UNUserNotificationCenter.current()
        guard await center.notificationSettings().authorizationStatus == .notDetermined else { return }
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
    }

    /// Turns a kind on or off. Turning one on forgets what it saw, so it learns again.
    public func set(_ kind: AlertKind, on: Bool) {
        settings.set(kind, on: on, seen: seen)
        if on { Task { await requestPermissionIfNeeded() } }
    }

    // MARK: Checking

    public func check() async {
        guard let environment, !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        let feeds = (builtInFeeds(environment) + environment.registry.alertFeeds(instances: environment.enabledInstances(), context: environment.context))
            .filter { settings.isOn($0.kind) }
        guard !feeds.isEmpty else { return }
        let results = await withTaskGroup(of: (Int, [AlertItem]?).self) { group in
            for (index, feed) in feeds.enumerated() {
                let check = feed.check
                group.addTask { (index, await check()) }
            }
            var results: [Int: [AlertItem]] = [:]
            for await (index, items) in group {
                if let items { results[index] = items }
            }
            return results
        }
        for (index, feed) in feeds.enumerated() {
            guard let items = results[index] else { continue }
            let fresh = feed.isDirect ? items : seen.diff(key: feed.key, current: items)
            post(fresh, kind: feed.kind, key: feed.key)
        }
    }

    /// Posts one notification per group (a series' episodes imported together are one), or
    /// one summary when a check still found more than five (a server coming back with a long list).
    func post(_ found: [AlertItem], kind: AlertKind, key: String) {
        let items = AlertGrouping.merge(found, verb: kind.verb)
        guard !items.isEmpty else { return }
        if items.count > 5 {
            let summary = AlertItem(id: "summary-\(UUID().uuidString)", title: kind.title,
                                    body: "\(items.count) new: " + items.prefix(3).map(\.title).joined(separator: ", ") + "…",
                                    route: items[0].route)
            deliver(summary, kind: kind, key: key)
        } else {
            for item in items { deliver(item, kind: kind, key: key) }
        }
    }

    /// Posts one notification now, if its kind is on.
    public func deliver(_ item: AlertItem, kind: AlertKind, key: String? = nil) {
        guard settings.isOn(kind) else { return }
        let content = UNMutableNotificationContent()
        content.title = item.title
        content.body = item.body
        content.sound = .default
        content.threadIdentifier = item.group.map { "\(kind.id).\($0)" } ?? kind.id
        content.userInfo = ["route": item.route.rawValue]
        let request = UNNotificationRequest(identifier: "\(key ?? kind.id).\(item.id)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { @Sendable _ in }
    }

    // MARK: Built-in feeds

    private func builtInFeeds(_ environment: AppEnvironment) -> [AlertFeed] {
        var feeds: [AlertFeed] = []
        let context = environment.context
        for instance in environment.enabledInstances() {
            guard let module = environment.registry.module(for: instance.kindID) else { continue }
            let server = instance.name
            if let history = module.historySource(for: instance, context: context) {
                feeds.append(AlertFeed(kind: .downloadImported, serverID: instance.id) {
                    guard let page = try? await history.history(page: 1, pageSize: 20, filter: .imported) else { return nil }
                    return page.items.map { item in
                        AlertItem(id: item.id, title: item.mediaTitle,
                                  body: ["Imported", item.episode, item.quality].compactMap { $0 }.joined(separator: " · ") + " on \(server)",
                                  route: .activity, group: "\(server)|\(item.mediaTitle)", short: AlertGrouping.short(item.episode))
                    }
                })
            }
            if let queue = module.activitySource(for: instance, context: context) {
                let history = module.historySource(for: instance, context: context)
                // Queue and history in one feed, both keyed by the download, so a download that
                // turns Failed in the queue and then gets a failure in history notifies once.
                feeds.append(AlertFeed(kind: .downloadFailed, serverID: instance.id) {
                    guard let items = try? await queue.items() else { return nil }
                    var alerts = items.filter { $0.status == .warning || $0.status == .failed }.map { item in
                        AlertItem(id: item.downloadID.map { "dl|\($0.lowercased())" } ?? item.id, title: item.title,
                                  body: [item.subtitle, item.message ?? "Needs attention"].compactMap { $0 }.joined(separator: " · "),
                                  route: .activity, group: "\(server)|\(item.title)", short: AlertGrouping.short(item.subtitle))
                    }
                    if let history {
                        guard let page = try? await history.history(page: 1, pageSize: 20, filter: .failed) else { return nil }
                        alerts += page.items.map { item in
                            AlertItem(id: item.downloadID.map { "dl|\($0.lowercased())" } ?? item.id, title: item.mediaTitle,
                                      body: ["Download failed", item.episode].compactMap { $0 }.joined(separator: " · ") + " on \(server)",
                                      route: .activity, group: "\(server)|\(item.mediaTitle)", short: AlertGrouping.short(item.episode))
                        }
                    }
                    return alerts
                })
                feeds.append(AlertFeed(kind: .downloadStarted, serverID: instance.id) {
                    guard let items = try? await queue.items() else { return nil }
                    return items.map { item in
                        AlertItem(id: item.id, title: item.title,
                                  body: ["Started downloading", item.subtitle].compactMap { $0 }.joined(separator: " · "),
                                  route: .activity, group: "\(server)|\(item.title)", short: AlertGrouping.short(item.subtitle))
                    }
                })
            }
            if let status = module.statusSource(for: instance, context: context) {
                feeds.append(AlertFeed(kind: .healthWarning, serverID: instance.id) {
                    guard let entries = try? await status.healthWarnings() else { return nil }
                    return entries.compactMap { entry in
                        guard let message = entry.message, entry.type?.lowercased() != "ok" else { return nil }
                        return AlertItem(id: "\(entry.source ?? "")|\(message)", title: "\(server) Health",
                                         body: message, route: .home)
                    }
                })
            }
        }
        let seen = seen
        let sources = environment.machineSources().map { (server: $0.instance.id, source: $0.source) }
        if !sources.isEmpty {
            let key = "\(AlertKind.machineStatus.id).all"
            feeds.append(AlertFeed(kind: .machineStatus, key: key, isDirect: true) {
                var names: [String: String] = [:]
                var states: [String: String] = [:]
                // In parallel: an unreachable SSH host takes seconds, and background time is short.
                let loaded = await withTaskGroup(of: (UUID, [MachineSummary]?).self) { group in
                    for (server, source) in sources {
                        group.addTask { (server, try? await source.machines()) }
                    }
                    var all: [(UUID, [MachineSummary])] = []
                    for await (server, machines) in group {
                        if let machines { all.append((server, machines)) }
                    }
                    return all
                }
                for (server, machines) in loaded {
                    for machine in machines {
                        let id = "\(server.uuidString.lowercased())|\(machine.id.key)"
                        switch machine.status {
                        case .up: states[id] = "up"
                        case .down: states[id] = "down"
                        default: continue
                        }
                        names[id] = machine.name
                    }
                }
                // Every machine down at once means the phone can't reach home (away without a
                // fallback, or offline), not that they all went down: check again later.
                guard !states.isEmpty, states.values.contains("up") else { return nil }
                return seen.changes(key: key, states: states).map { change in
                    let name = names[change.id] ?? "A machine"
                    return AlertItem(id: "\(change.id)|\(change.new)|\(Int(Date.now.timeIntervalSince1970))",
                                     title: change.new == "down" ? "\(name) Is Offline" : "\(name) Is Back",
                                     body: change.new == "down" ? "Foyer can't reach \(name)." : "\(name) is up again.",
                                     route: .home)
                }
            })
        }
        return feeds
    }
}
