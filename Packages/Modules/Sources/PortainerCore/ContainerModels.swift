import Core
import Foundation
import Observation

/// Which containers the list shows.
public enum ContainerFilter: String, CaseIterable, Sendable, Hashable {
    case all, running, stopped

    public var title: String {
        switch self {
        case .all: "All"
        case .running: "Running"
        case .stopped: "Stopped"
        }
    }
}

/// Containers of one stack; `stack` nil is everything started outside a stack.
public struct ContainerGroup: Hashable, Sendable, Identifiable {
    public let stack: String?
    public let containers: [DockerContainer]
    public var id: String { stack ?? "" }
    public var title: String { stack ?? "Other" }
}

/// One environment's containers: grouped by stack, filtered, searched, and acted on.
@MainActor
@Observable
public final class ContainersModel {
    public private(set) var containers: Loadable<[DockerContainer]> = .idle
    public var filter: ContainerFilter = .all
    public var search = ""

    public let env: Int
    @ObservationIgnored private let client: any PortainerServicing

    public init(env: Int, client: any PortainerServicing) {
        self.env = env
        self.client = client
    }

    public func load() async {
        let previous = containers.value
        containers = .loading(previous: previous)
        do throws(APIError) {
            containers = .loaded(try await client.containers(env: env))
        } catch {
            containers = error == .cancelled ? .restoring(previous) : .failed(error, previous: previous)
        }
    }

    /// Stacks by name, "Other" last; containers by name inside each.
    public var groups: [ContainerGroup] {
        let needle = search.trimmingCharacters(in: .whitespaces)
        let shown = (containers.value ?? []).filter { container in
            switch filter {
            case .all: break
            case .running: guard container.state.isRunning else { return false }
            case .stopped: guard !container.state.isRunning else { return false }
            }
            guard !needle.isEmpty else { return true }
            return [container.name, container.image, container.stack ?? ""].contains { $0.localizedCaseInsensitiveContains(needle) }
        }
        let byStack = Dictionary(grouping: shown, by: \.stack)
        return byStack.keys
            .sorted { a, b in
                switch (a, b) {
                case (nil, _): false
                case (_, nil): true
                case let (a?, b?): a.localizedCaseInsensitiveCompare(b) == .orderedAscending
                }
            }
            .map { stack in
                ContainerGroup(stack: stack, containers: (byStack[stack] ?? []).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending })
            }
    }

    /// Every action reloads the list afterwards, even when it failed, so no row is left stale.
    public func perform(_ action: ContainerAction, on container: DockerContainer) async throws(APIError) {
        try await reloading { () async throws(APIError) in try await client.perform(action, env: env, id: container.id) }
    }

    @discardableResult
    public func recreate(_ container: DockerContainer, pullImage: Bool) async throws(APIError) -> String {
        var newID = container.id
        try await reloading { () async throws(APIError) in newID = try await client.recreate(env: env, id: container.id, pullImage: pullImage) }
        return newID
    }

    public func rename(_ container: DockerContainer, to name: String) async throws(APIError) {
        try await reloading { () async throws(APIError) in try await client.rename(env: env, id: container.id, to: name) }
    }

    public func remove(_ container: DockerContainer, volumes: Bool) async throws(APIError) {
        try await reloading { () async throws(APIError) in try await client.remove(env: env, id: container.id, volumes: volumes) }
    }

    private func reloading(_ work: () async throws(APIError) -> Void) async throws(APIError) {
        do throws(APIError) {
            try await work()
        } catch {
            await load()
            throw error
        }
        await load()
    }
}

/// One container's settings, live use and actions.
@MainActor
@Observable
public final class ContainerModel {
    public private(set) var details: Loadable<ContainerDetails> = .idle
    public private(set) var stats: StatsSample?
    public private(set) var rates: (received: Double, sent: Double)?
    /// Follows the container through a Recreate, which gives it a new id.
    public private(set) var id: String

    public let env: Int
    @ObservationIgnored private let client: any PortainerServicing

    public init(env: Int, id: String, client: any PortainerServicing) {
        self.env = env
        self.id = id
        self.client = client
    }

    public func load() async {
        let previous = details.value
        details = .loading(previous: previous)
        do throws(APIError) {
            details = .loaded(try await client.inspect(env: env, id: id))
        } catch {
            details = error == .cancelled ? .restoring(previous) : .failed(error, previous: previous)
        }
    }

    /// One reading; network rates come from the change since the last one.
    public func refreshStats() async {
        guard let sample = try? await client.stats(env: env, id: id) else { return }
        if let previous = stats { rates = StatsSample.rates(from: previous, to: sample) }
        stats = sample
    }

    public func perform(_ action: ContainerAction) async throws(APIError) {
        do throws(APIError) {
            try await client.perform(action, env: env, id: id)
        } catch {
            await load()
            throw error
        }
        await load()
    }

    public func recreate(pullImage: Bool) async throws(APIError) {
        let newID: String
        do throws(APIError) {
            newID = try await client.recreate(env: env, id: id, pullImage: pullImage)
        } catch {
            await load()
            throw error
        }
        id = newID
        stats = nil
        rates = nil
        await load()
    }

    public func rename(to name: String) async throws(APIError) {
        do throws(APIError) {
            try await client.rename(env: env, id: id, to: name)
        } catch {
            await load()
            throw error
        }
        await load()
    }

    /// On success the screen closes; on failure it reloads, so a container removed elsewhere shows as gone.
    public func remove(volumes: Bool) async throws(APIError) {
        do throws(APIError) {
            try await client.remove(env: env, id: id, volumes: volumes)
        } catch {
            await load()
            throw error
        }
    }
}

/// A container's log: how much, follow by polling, timestamps, search and share.
@MainActor
@Observable
public final class LogsModel {
    public private(set) var lines: [LogLine] = []
    public private(set) var state: Loadable<Int> = .idle
    public var tail: LogTail {
        didSet { defaults.set(tail.stored, forKey: Keys.tail) }
    }
    public var showTimestamps: Bool {
        didSet { defaults.set(showTimestamps, forKey: Keys.timestamps) }
    }
    public var follow: Bool {
        didSet { defaults.set(follow, forKey: Keys.follow) }
    }
    public var search = ""
    @ObservationIgnored private let defaults: UserDefaults

    private enum Keys {
        static let tail = "portainer.logs.tail"
        static let timestamps = "portainer.logs.timestamps"
        static let follow = "portainer.logs.follow"
    }

    public let env: Int
    public let id: String
    @ObservationIgnored private let client: any PortainerServicing

    public init(env: Int, id: String, client: any PortainerServicing, defaults: UserDefaults = .standard) {
        self.env = env
        self.id = id
        self.client = client
        self.defaults = defaults
        // Remembered from the last log the user opened; timestamps start on.
        tail = (defaults.object(forKey: Keys.tail) as? Int).map(LogTail.init(stored:)) ?? .last(100)
        showTimestamps = defaults.object(forKey: Keys.timestamps) as? Bool ?? true
        follow = defaults.bool(forKey: Keys.follow)
    }

    /// Replaces the lines with the last `tail` of the log.
    public func load() async {
        state = .loading(previous: state.value)
        do throws(APIError) {
            lines = try await client.logs(env: env, id: id, tail: tail, since: nil)
            state = .loaded(lines.count)
        } catch {
            state = error == .cancelled ? .restoring(state.value) : .failed(error, previous: state.value)
        }
    }

    /// Adds lines newer than the last one shown (Docker's `since` includes the boundary).
    public func poll() async {
        let last = lines.last { $0.time != nil }?.time
        // Without a time to start from, asking again would repeat the whole log.
        if last == nil, !lines.isEmpty { return }
        guard let fresh = try? await client.logs(env: env, id: id, tail: .all, since: last) else { return }
        let lastInstant = last.flatMap(DockerLogs.instant)
        let newer = fresh.filter { line in
            guard let lastInstant else { return true }
            guard let instant = line.time.flatMap(DockerLogs.instant) else { return false }
            return (instant.seconds, instant.nanoseconds) > (lastInstant.seconds, lastInstant.nanoseconds)
        }
        lines += newer
    }

    public var visibleLines: [LogLine] {
        let needle = search.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return lines }
        return lines.filter { $0.text.localizedCaseInsensitiveContains(needle) }
    }

    /// The visible lines as text, with times when they're shown.
    public var shareText: String {
        visibleLines.map { line in
            if showTimestamps, let time = line.time { return "\(time) \(line.text)" }
            return line.text
        }
        .joined(separator: "\n")
    }
}

extension LogTail {
    /// Kept in settings as a number: 0 means the whole log.
    var stored: Int {
        switch self {
        case let .last(count): count
        case .all: 0
        }
    }

    init(stored: Int) {
        self = stored > 0 ? .last(stored) : .all
    }
}
