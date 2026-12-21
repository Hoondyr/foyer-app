import Core
import Foundation
@testable import BeszelCore

/// Answers from canned values; a range can be held open to test races.
actor FakeBeszel: BeszelServicing {
    var systemList: [BeszelSystem] = []
    var statsByRange: [ChartRange: [StatsRecord]] = [:]
    var statsError: APIError?
    var detailsValue: SystemDetails?
    var held: Set<ChartRange> = []
    private var waiting: [ChartRange: CheckedContinuation<Void, Never>] = [:]
    private(set) var statsCalls: [ChartRange] = []
    var latest: StatsRecord?
    var latestError: APIError?
    private(set) var latestCalls = 0

    func setSystems(_ systems: [BeszelSystem]) { systemList = systems }
    func setStats(_ records: [StatsRecord], for range: ChartRange) { statsByRange[range] = records }
    func failStats(_ error: APIError?) { statsError = error }
    func setLatest(_ record: StatsRecord?) { latest = record }
    func failLatest(_ error: APIError?) { latestError = error }
    func hold(_ range: ChartRange) { held.insert(range) }
    func release(_ range: ChartRange) { held.remove(range); waiting.removeValue(forKey: range)?.resume() }
    func isWaiting(_ range: ChartRange) -> Bool { waiting[range] != nil }

    func systems() async throws(APIError) -> [BeszelSystem] { systemList }
    func details(system: String) async throws(APIError) -> SystemDetails? { detailsValue }

    func stats(system: String, range: ChartRange, now: Date) async throws(APIError) -> [StatsRecord] {
        statsCalls.append(range)
        if held.contains(range) { await withCheckedContinuation { waiting[range] = $0 } }
        if let statsError { throw statsError }
        return statsByRange[range] ?? []
    }

    func latestStats(system: String) async throws(APIError) -> StatsRecord? {
        latestCalls += 1
        if let latestError { throw latestError }
        return latest
    }

    func containerStats(system: String, range: ChartRange, now: Date) async throws(APIError) -> [ContainerStatsRecord] { [] }
    func containers(system: String) async throws(APIError) -> [BeszelContainer] { [] }
    func alerts(system: String) async throws(APIError) -> [BeszelAlert] { [] }
    func smartDevices(system: String) async throws(APIError) -> [SmartDevice] { [] }
    func zfsPools(system: String) async throws(APIError) -> [ZfsPool] { [] }
    func version() async throws(APIError) -> String { "0.21.2" }
}

func record(_ minute: Int, _ build: (inout SystemStats) -> Void) -> StatsRecord {
    var stats = SystemStats()
    build(&stats)
    return StatsRecord(created: Date(timeIntervalSince1970: TimeInterval(minute * 60)), stats: stats)
}

/// Waits up to two seconds for `condition`, so a broken model fails the test instead of hanging it.
func waitUntil(_ condition: @Sendable () async -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + .seconds(10)
    while ContinuousClock.now < deadline {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return false
}
