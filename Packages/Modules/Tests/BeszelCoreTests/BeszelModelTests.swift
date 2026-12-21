import Core
import Foundation
import Testing
import TestSupport
@testable import BeszelCore

@Suite struct BeszelMachinesTests {
    let hub = ServerTag(id: UUID(), name: "Home Beszel")

    @Test func mapsSystemToSummary() async throws {
        var info = SystemInfo(uptime: 86_400, cpu: 31.2, memoryPercent: 64.5, diskPercent: 78.1, temperature: 54)
        info.loadAverage = [1, 2, 3]
        let updated = Date(timeIntervalSince1970: 1000)
        let fake = FakeBeszel()
        await fake.setSystems([BeszelSystem(id: "s1", name: "nas", status: .up, host: "10.0.0.2", info: info, updated: updated)])
        let machines = try await BeszelMachines(server: hub, client: fake).machines()
        let nas = try #require(machines.first)
        #expect(nas.id == MachineID(server: hub.id, key: "s1"))
        #expect(nas.cpu == 31.2)
        #expect(nas.memory == 64.5)
        #expect(nas.disk == 78.1)
        #expect(nas.temperature == 54)
        #expect(nas.uptime == 86_400)
        #expect(nas.lastSeen == updated)
        #expect(nas.kindID == "beszel")
        #expect(nas.serverName == "Home Beszel")
        #expect(nas.host == "10.0.0.2")
    }

    @Test func downSystemKeepsLastSeenButNoBars() async throws {
        let updated = Date(timeIntervalSince1970: 5000)
        let fake = FakeBeszel()
        await fake.setSystems([BeszelSystem(id: "s2", name: "pi", status: .down, info: SystemInfo(uptime: 0, cpu: 0, memoryPercent: 0, diskPercent: 0), updated: updated)])
        let pi = try #require(try await BeszelMachines(server: hub, client: fake).machines().first)
        #expect(pi.status == .down)
        #expect(pi.lastSeen == updated)
        #expect(pi.cpu == nil)
        #expect(pi.uptime == nil)
        #expect(pi.disks.isEmpty)
    }

    @Test func listsRootThenOtherDisksByName() async throws {
        var info = SystemInfo(cpu: 10, diskPercent: 78.1)
        info.extraDiskPercent = ["Pool": 89, "media": 81.3]
        let fake = FakeBeszel()
        await fake.setSystems([BeszelSystem(id: "s1", name: "nas", status: .up, info: info)])
        let nas = try #require(try await BeszelMachines(server: hub, client: fake).machines().first)
        #expect(nas.disks == [
            DiskUsage(name: "Root", percent: 78.1),
            DiskUsage(name: "media", percent: 81.3),
            DiskUsage(name: "Pool", percent: 89),
        ])
    }
}

@Suite struct BeszelDiskSizeTests {
    let hub = ServerTag(id: UUID(), name: "Home Beszel")

    @Test func machinesFillDiskSizes() async throws {
        var info = SystemInfo(cpu: 10, diskPercent: 19.2)
        info.extraDiskPercent = ["media": 71]
        let fake = FakeBeszel()
        await fake.setSystems([BeszelSystem(id: "s1", name: "nas", status: .up, info: info)])
        await fake.setLatest(record(1) {
            $0.diskTotalGB = 250
            $0.diskUsedGB = 48
            $0.extraDisks = ["media": ExtraDisk(totalGB: 10000, usedGB: 7100)]
        })
        let nas = try #require(try await BeszelMachines(server: hub, client: fake).machines().first)
        #expect(nas.disks == [
            DiskUsage(name: "Root", percent: 19.2, usedGB: 48, totalGB: 250),
            DiskUsage(name: "media", percent: 71, usedGB: 7100, totalGB: 10000),
        ])
    }

    @Test func machinesKeepPercentWhenStatsFail() async throws {
        let fake = FakeBeszel()
        await fake.setSystems([BeszelSystem(id: "s1", name: "nas", status: .up, info: SystemInfo(cpu: 10, diskPercent: 19.2))])
        await fake.failLatest(.timedOut)
        let nas = try #require(try await BeszelMachines(server: hub, client: fake).machines().first)
        #expect(nas.disks == [DiskUsage(name: "Root", percent: 19.2)])
    }

    @Test func machinesSplitNetworkDownAndUp() async throws {
        let fake = FakeBeszel()
        await fake.setSystems([BeszelSystem(id: "s1", name: "nas", status: .up, info: SystemInfo(cpu: 10))])
        await fake.setLatest(record(1) { $0.bandwidth = [2_000, 9_000] })
        let nas = try #require(try await BeszelMachines(server: hub, client: fake).machines().first)
        #expect(nas.networkUp == 2_000)
        #expect(nas.networkDown == 9_000)
    }

    @Test func networkDownAndUpFallBackToMegabytes() async throws {
        let fake = FakeBeszel()
        await fake.setSystems([BeszelSystem(id: "s1", name: "nas", status: .up, info: SystemInfo(cpu: 10))])
        await fake.setLatest(record(1) { $0.networkSentMB = 1; $0.networkReceivedMB = 2 })
        let nas = try #require(try await BeszelMachines(server: hub, client: fake).machines().first)
        #expect(nas.networkUp == 1_048_576)
        #expect(nas.networkDown == 2_097_152)
    }

    @Test func downMachineSkipsStatsCall() async throws {
        let fake = FakeBeszel()
        await fake.setSystems([BeszelSystem(id: "s1", name: "nas", status: .down)])
        _ = try await BeszelMachines(server: hub, client: fake).machines()
        #expect(await fake.latestCalls == 0)
    }
}

@Suite struct ChartSeriesTests {
    @Test func memoryPercentPrefersBytes() {
        let records = [record(1) { $0.memoryBytes = [100, 25, 10, 0]; $0.memoryPercent = 90 }, record(2) { $0.memoryPercent = 40 }]
        #expect(ChartSeries.memoryPercent(records).map(\.value) == [25, 40])
    }

    @Test func temperaturesTopSixByLatest() {
        let first = record(1) { stats in for i in 0..<8 { stats.temperatures["s\(i)"] = 100 } }
        let last = record(2) { stats in for i in 0..<8 { stats.temperatures["s\(i)"] = Double(i * 10) } }
        let names = Set(ChartSeries.temperatures([first, last]).map(\.series))
        #expect(names == ["s2", "s3", "s4", "s5", "s6", "s7"])
    }

    @Test func missingKeysGiveEmptySeries() {
        let records = [record(1) { $0.cpu = 10 }]
        #expect(ChartSeries.diskIO(records).isEmpty)
        #expect(ChartSeries.network(records).isEmpty)
        #expect(ChartSeries.temperatures(records).isEmpty)
        #expect(ChartSeries.gpu(records).isEmpty)
        #expect(ChartSeries.cpu(records).map(\.value) == [10])
    }

    @Test func networkFallsBackToOldMegabytes() {
        let records = [record(1) { $0.networkSentMB = 1; $0.networkReceivedMB = 2 }, record(2) { $0.bandwidth = [10, 20] }]
        let points = ChartSeries.network(records)
        #expect(points.filter { $0.series == "Sent" }.map(\.value) == [1_048_576, 10])
        #expect(points.filter { $0.series == "Received" }.map(\.value) == [2_097_152, 20])
    }

    @Test func perCoreAndInterfaceAndDisk() {
        let records = [record(1) {
            $0.cpuCores = [10, 20]
            $0.interfaces = ["eth0": [1, 2, 3, 4]]
            $0.extraDisks = ["media": ExtraDisk(readBytes: 5, writeBytes: 6)]
        }]
        #expect(Set(ChartSeries.cores(records).map(\.series)) == ["Core 0", "Core 1"])
        #expect(ChartSeries.interface(records, name: "eth0").map(\.value) == [1, 2])
        #expect(ChartSeries.extraDisk(records, name: "media").map(\.value) == [5, 6])
    }
}

@Suite struct DeviceDetailsTests {
    func latestFixture() throws -> StatsRecord {
        struct Page: Decodable { let items: [StatsRecord] }
        let page = try JSONDecoder.beszel.decode(Page.self, from: fixture("system_stats_1m", in: .module))
        return page.items[0]
    }

    @Test func listsEachDiskAndInterface() throws {
        let details = DeviceDetails.from(latest: try latestFixture(), details: nil)
        #expect(details.disks.map(\.id) == ["root", "backup", "media"])
        let media = try #require(details.disks.first { $0.id == "media" })
        #expect(media.read == 20_971_520)
        #expect(media.write == 2_097_152)
        #expect(media.utilisation == 12)
        #expect(details.disks.first { $0.id == "backup" }?.name == "Backup Disk")
        #expect(details.disks.first?.read == 5_242_880)
        #expect(details.interfaces.map(\.name) == ["eth0", "wlan0"])
        #expect(details.interfaces.last?.signal == -61)
        #expect(details.sensors.map(\.name) == ["acpitz", "cpu_thermal", "nvme0"])
        #expect(details.gpus.first?.name == "Radeon Vega 8")
        #expect(details.fans.map(\.value) == [1250])
        #expect(details.batteries.map(\.value) == [97])
        #expect(details.pools.first?.health == "ONLINE")
        #expect(details.cpu.perCore.count == 8)
        #expect(details.cpu.breakdown.map(\.name) == ["User", "System", "I/O Wait", "Steal", "IRQ", "Soft IRQ", "Nice"])
        #expect(details.memory.used == 8_388_608_000)
        #expect(details.memory.swapUsed == 104_857_600)
    }

    @Test func emptyWhenNotReported() {
        let details = DeviceDetails.from(latest: record(1) { $0.cpu = 5 }, details: nil)
        #expect(details.disks.isEmpty)
        #expect(details.interfaces.isEmpty)
        #expect(details.sensors.isEmpty)
        #expect(details.gpus.isEmpty)
        #expect(details.fans.isEmpty)
        #expect(details.pools.isEmpty)
        #expect(details.containers.isEmpty)
        #expect(details.cpu.usage == 5)
    }

    @Test func noRecordAtAll() {
        let details = DeviceDetails.from(latest: nil, details: nil)
        #expect(details.disks.isEmpty)
        #expect(details.cpu.usage == nil)
    }
}

@MainActor
@Suite struct MachineDetailModelTests {
    @Test func rangeChangeDropsStaleAnswer() async {
        let fake = FakeBeszel()
        await fake.setStats([record(1) { $0.cpu = 1 }], for: .day)
        await fake.setStats([record(2) { $0.cpu = 2 }], for: .week)
        await fake.hold(.day)
        let model = MachineDetailModel(systemID: "s1", client: fake)
        let day = Task { await model.setRange(.day) }
        let held = await waitUntil { await fake.isWaiting(.day) }
        await model.setRange(.week)
        await fake.release(.day)
        #expect(held)
        await day.value
        #expect(model.range == .week)
        #expect(model.stats.value?.map(\.stats.cpu) == [2])
    }

    @Test func cancelledLoadKeepsState() async {
        let fake = FakeBeszel()
        await fake.setStats([record(1) { $0.cpu = 7 }], for: .hour)
        let model = MachineDetailModel(systemID: "s1", client: fake)
        await model.load()
        await fake.failStats(.cancelled)
        await model.load()
        guard case let .loaded(records) = model.stats else {
            Issue.record("expected the earlier records, got \(model.stats)")
            return
        }
        #expect(records.map(\.stats.cpu) == [7])
    }

    @Test func failedStatsKeepsDetails() async {
        let fake = FakeBeszel()
        await fake.failStats(.timedOut)
        let model = MachineDetailModel(systemID: "s1", client: fake)
        await model.load()
        guard case .failed(.timedOut, _) = model.stats else {
            Issue.record("expected failed stats, got \(model.stats)")
            return
        }
        guard case .loaded = model.details else {
            Issue.record("expected details to load, got \(model.details)")
            return
        }
    }
}
