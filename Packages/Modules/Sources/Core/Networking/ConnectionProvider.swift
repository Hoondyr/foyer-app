import Foundation

/// Resolves where to reach an instance right now. v1 uses one fixed URL; automatic
/// LAN/remote switching will be another provider behind this same protocol.
public protocol ConnectionProvider: Sendable {
    func connection(for instance: ServiceInstance) async throws(APIError) -> Connection
}

public struct StaticConnectionProvider: ConnectionProvider {
    private let secrets: any SecretStore

    public init(secrets: any SecretStore) {
        self.secrets = secrets
    }

    public func connection(for instance: ServiceInstance) async throws(APIError) -> Connection {
        Connection(baseURL: instance.baseURL, apiKey: try secrets.apiKey(for: instance))
    }
}

extension SecretStore {
    /// The instance's API key, or `.missingAPIKey`.
    func apiKey(for instance: ServiceInstance) throws(APIError) -> String {
        let key: String?
        do {
            key = try secret(for: instance.id.uuidString)
        } catch {
            throw .missingAPIKey
        }
        guard let key, !key.isEmpty else { throw .missingAPIKey }
        return key
    }
}

/// Picks between an instance's main and fallback URL by asking which one answers, and
/// remembers the choice so ordinary requests don't wait on a probe.
///
/// - Without a fallback, the main URL is used and nothing is probed.
/// - The remembered URL is tried first, then the other one. If neither answers, the main
///   URL is used so the normal error shows.
/// - A choice older than `recheckAfter`, or marked stale (network change, foreground),
///   is probed again before use.
public actor FailoverConnectionProvider: ConnectionProvider {
    private struct Route {
        let main: URL
        let fallback: URL
        var chosen: URL
        var checkedAt: ContinuousClock.Instant
        var stale = false
        /// Neither URL answered: check again soon instead of trusting the main URL for the full period.
        var unanswered = false
    }

    private struct Probe {
        let main: URL
        let fallback: URL
        let generation: Int
        let task: Task<URL?, Never>
    }

    private let secrets: any SecretStore
    private let prober: any URLProber
    private let recheckAfter: Duration
    private let mainWindow: Duration
    private let fallbackWindow: Duration
    private let now: @Sendable () -> ContinuousClock.Instant
    private let onRouteChange: @Sendable (UUID, URL) -> Void
    /// Per kind id, how its servers answer a reachability check.
    private let probeRule: @Sendable (String) -> ProbeRule
    private var routes: [UUID: Route] = [:]
    private var probes: [UUID: Probe] = [:]
    /// The URL pair each instance was last asked for, so a probe for edited-away URLs isn't saved.
    private var latest: [UUID: (main: URL, fallback: URL)] = [:]
    /// Goes up on every network change, so probes started on the old network don't count as fresh.
    private var generation = 0

    public init(
        secrets: any SecretStore,
        prober: any URLProber,
        recheckAfter: Duration = .seconds(30),
        mainWindow: Duration = .seconds(2),
        fallbackWindow: Duration = .seconds(8),
        now: @escaping @Sendable () -> ContinuousClock.Instant = { .now },
        onRouteChange: @escaping @Sendable (UUID, URL) -> Void = { _, _ in },
        probeRule: @escaping @Sendable (String) -> ProbeRule = { _ in .arrPing() }
    ) {
        self.probeRule = probeRule
        self.secrets = secrets
        self.prober = prober
        self.recheckAfter = recheckAfter
        self.mainWindow = mainWindow
        self.fallbackWindow = fallbackWindow
        self.now = now
        self.onRouteChange = onRouteChange
    }

    public func connection(for instance: ServiceInstance) async throws(APIError) -> Connection {
        let key = try secrets.apiKey(for: instance)
        guard let fallback = instance.fallbackURL else {
            return Connection(baseURL: instance.baseURL, apiKey: key)
        }
        let probe = RuleProber(base: prober, rule: probeRule(instance.kindID))
        return Connection(baseURL: await resolve(instance.id, main: instance.baseURL, fallback: fallback, prober: probe), apiKey: key)
    }

    /// Call after a network change or when the app comes back: every choice is checked again
    /// on next use, starting with the main URL so being back home switches back to it.
    public func markStale() {
        generation += 1
        for id in routes.keys { routes[id]?.stale = true }
    }

    public func activeURL(for id: UUID) -> URL? { routes[id]?.chosen }

    private func resolve(_ id: UUID, main: URL, fallback: URL, prober: any URLProber) async -> URL {
        latest[id] = (main, fallback)
        if let route = routes[id], route.main != main || route.fallback != fallback {
            routes[id] = nil
        }
        let known = routes[id]
        if let route = known, !route.stale, now() - route.checkedAt < (route.unanswered ? Self.unansweredRecheck : recheckAfter) {
            return route.chosen
        }
        if let running = probes[id], running.main == main, running.fallback == fallback, running.generation == generation {
            return await running.task.value ?? main
        }

        // A periodic recheck first asks only the URL in use, so there's no delay away from home.
        // Otherwise both are asked at once: the main URL wins if it answers within its short
        // window, and the fallback gets longer, since a VPN address can be slow the first time.
        let remembered = (known?.stale == false && known?.unanswered == false) ? known?.chosen : nil
        let startedIn = generation
        let mainWindow = mainWindow, fallbackWindow = fallbackWindow
        let task = Task<URL?, Never> {
            if let remembered, await prober.answers(remembered, timeout: remembered == main ? mainWindow : fallbackWindow) {
                return remembered
            }
            return await Self.race(main: main, fallback: fallback, prober: prober, mainWindow: mainWindow, fallbackWindow: fallbackWindow)
        }
        probes[id] = Probe(main: main, fallback: fallback, generation: startedIn, task: task)
        let answer = await task.value
        let chosen = answer ?? main
        if probes[id]?.task == task { probes[id] = nil }

        // The URLs may have been edited while probing: only the current pair is remembered.
        if let wanted = latest[id], wanted.main == main, wanted.fallback == fallback {
            let current = routes[id].flatMap { $0.main == main && $0.fallback == fallback ? $0 : nil }
            if let previous = current?.chosen ?? known?.chosen, previous != chosen { onRouteChange(id, chosen) }
            routes[id] = Route(
                main: main, fallback: fallback, chosen: chosen, checkedAt: now(),
                stale: startedIn != generation, unanswered: answer == nil
            )
        }
        return chosen
    }

    static let unansweredRecheck: Duration = .seconds(5)

    /// Asks both URLs at once. The main URL wins if it answers in its window; the fallback wins
    /// once it answers and the main URL has given up. Nil when neither answers.
    static func race(main: URL, fallback: URL, prober: any URLProber, mainWindow: Duration, fallbackWindow: Duration) async -> URL? {
        await withTaskGroup(of: (URL, Bool).self) { group in
            group.addTask { (main, await prober.answers(main, timeout: mainWindow)) }
            group.addTask { (fallback, await prober.answers(fallback, timeout: fallbackWindow)) }
            var mainDone = false
            var fallbackAnswered = false
            for await (url, answered) in group {
                if url == main {
                    mainDone = true
                    if answered {
                        group.cancelAll()
                        return main
                    }
                    if fallbackAnswered { return fallback }
                } else if answered {
                    if mainDone { return fallback }
                    fallbackAnswered = true
                }
            }
            return fallbackAnswered ? fallback : nil
        }
    }
}

/// Probes with a kind's rule (Bazarr's `api/system/ping`, Beszel's `api/health`), while the
/// URL that wins stays the base URL.
struct RuleProber: URLProber {
    let base: any URLProber
    let rule: ProbeRule

    func answers(_ baseURL: URL, timeout: Duration) async -> Bool {
        await base.answers(baseURL, rule: rule, timeout: timeout)
    }
}
