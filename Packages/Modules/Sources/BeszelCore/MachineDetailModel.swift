import Core
import Foundation
import Observation

/// One machine's screen: facts, history for the chosen range, containers, alerts and drives.
/// Each part loads on its own, so a hub without S.M.A.R.T. data still shows its charts.
@MainActor
@Observable
public final class MachineDetailModel {
    public private(set) var range: ChartRange
    public private(set) var details: Loadable<SystemDetails?> = .idle
    public private(set) var stats: Loadable<[StatsRecord]> = .idle
    public private(set) var containerStats: Loadable<[ContainerStatsRecord]> = .idle
    public private(set) var alerts: Loadable<[BeszelAlert]> = .idle
    public private(set) var smart: Loadable<[SmartDevice]> = .idle
    public private(set) var zfs: Loadable<[ZfsPool]> = .idle

    @ObservationIgnored private let systemID: String
    @ObservationIgnored private let client: any BeszelServicing
    @ObservationIgnored private let now: @Sendable () -> Date
    /// Goes up with every range load, so a slower answer for an older range is dropped.
    @ObservationIgnored private var rangeGeneration = 0

    public init(systemID: String, client: any BeszelServicing, range: ChartRange = .hour, now: @escaping @Sendable () -> Date = Date.init) {
        self.systemID = systemID
        self.client = client
        self.range = range
        self.now = now
    }

    /// Everything Beszel reports for the machine, from the latest record and the lists.
    public var deviceDetails: DeviceDetails {
        DeviceDetails.from(
            latest: stats.value?.last { $0.stats.cpu != nil } ?? stats.value?.last,
            details: details.value ?? nil, smart: smart.value ?? [], zfs: zfs.value ?? [],
            containers: containerStats.value?.last
        )
    }

    public func load() async {
        let system = systemID, client = client
        let previous = (details.value, alerts.value, smart.value, zfs.value)
        details = .loading(previous: previous.0)
        alerts = .loading(previous: previous.1)
        smart = .loading(previous: previous.2)
        zfs = .loading(previous: previous.3)
        async let ranged: Void = loadRange()
        async let facts = Self.result { () async throws(APIError) -> SystemDetails? in try await client.details(system: system) }
        async let alertList = Self.result { () async throws(APIError) -> [BeszelAlert] in try await client.alerts(system: system) }
        async let drives = Self.result { () async throws(APIError) -> [SmartDevice] in try await client.smartDevices(system: system) }
        async let pools = Self.result { () async throws(APIError) -> [ZfsPool] in try await client.zfsPools(system: system) }
        details = Self.state(await facts, previous: previous.0)
        alerts = Self.state(await alertList, previous: previous.1)
        smart = Self.state(await drives, previous: previous.2)
        zfs = Self.state(await pools, previous: previous.3)
        await ranged
    }

    /// Picks a range and loads its history; only the last range picked lands.
    public func setRange(_ range: ChartRange) async {
        self.range = range
        await loadRange()
    }

    private func loadRange() async {
        rangeGeneration += 1
        let generation = rangeGeneration
        let system = systemID, client = client, range = range, now = now()
        let previousStats = stats.value, previousContainers = containerStats.value
        stats = .loading(previous: previousStats)
        containerStats = .loading(previous: previousContainers)
        async let history = Self.result { () async throws(APIError) -> [StatsRecord] in try await client.stats(system: system, range: range, now: now) }
        async let perContainer = Self.result { () async throws(APIError) -> [ContainerStatsRecord] in
            try await client.containerStats(system: system, range: range, now: now)
        }
        let (statsResult, containerResult) = await (history, perContainer)
        guard generation == rangeGeneration else { return }
        stats = Self.state(statsResult, previous: previousStats)
        containerStats = Self.state(containerResult, previous: previousContainers)
    }

    nonisolated private static func result<T: Sendable>(_ call: @Sendable () async throws(APIError) -> T) async -> Result<T, APIError> {
        do throws(APIError) {
            return .success(try await call())
        } catch {
            return .failure(error)
        }
    }

    nonisolated private static func state<T: Sendable>(_ result: Result<T, APIError>, previous: T?) -> Loadable<T> {
        switch result {
        case let .success(value): .loaded(value)
        case let .failure(error):
            error == .cancelled || Task.isCancelled ? .restoring(previous) : .failed(error, previous: previous)
        }
    }
}
