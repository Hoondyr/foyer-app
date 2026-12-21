import Core
import Foundation
import Testing
@testable import PortainerCore

@MainActor
@Suite struct ContainersModelTests {
    let containers = [
        DockerContainer(id: "1", name: "sonarr", image: "linuxserver/sonarr", state: .running, stack: "media"),
        DockerContainer(id: "2", name: "radarr", image: "linuxserver/radarr", state: .exited, stack: "media"),
        DockerContainer(id: "3", name: "portainer", image: "portainer/portainer-ce", state: .running),
        DockerContainer(id: "4", name: "backup", image: "restic/restic", state: .exited, stack: "Tools"),
    ]

    func model() async -> (ContainersModel, FakePortainer) {
        let fake = FakePortainer()
        await fake.set(containers: containers, env: 1)
        let model = ContainersModel(env: 1, client: fake)
        await model.load()
        return (model, fake)
    }

    @Test func groupsByStackOtherLast() async {
        let (model, _) = await model()
        #expect(model.groups.map(\.title) == ["media", "Tools", "Other"])
        #expect(model.groups.first?.containers.map(\.name) == ["radarr", "sonarr"])
    }

    @Test func filterRunningAndStopped() async {
        let (model, _) = await model()
        model.filter = .running
        #expect(model.groups.flatMap(\.containers).map(\.name).sorted() == ["portainer", "sonarr"])
        model.filter = .stopped
        #expect(model.groups.flatMap(\.containers).map(\.name).sorted() == ["backup", "radarr"])
    }

    @Test func searchMatchesNameImageAndStack() async {
        let (model, _) = await model()
        model.search = "RESTIC"
        #expect(model.groups.flatMap(\.containers).map(\.name) == ["backup"])
        model.search = "media"
        #expect(model.groups.flatMap(\.containers).count == 2)
        model.search = "sonarr"
        #expect(model.groups.flatMap(\.containers).map(\.name) == ["sonarr"])
    }

    @Test func actionReloadsEvenWhenItFails() async throws {
        let (model, fake) = await model()
        try await model.perform(.stop, on: containers[0])
        #expect(await fake.count("stop 1") == 1)
        #expect(await fake.count("containers") == 2)
        await fake.failActions(.notFound)
        await #expect(throws: APIError.notFound) { try await model.perform(.start, on: containers[1]) }
        #expect(await fake.count("containers") == 3)
    }

    @Test func recreateRenameAndRemoveReachTheServer() async throws {
        let (model, fake) = await model()
        try await model.recreate(containers[0], pullImage: true)
        try await model.rename(containers[0], to: "tv")
        try await model.remove(containers[1], volumes: true)
        #expect(await fake.count("recreate 1 pull=true") == 1)
        #expect(await fake.count("rename 1 tv") == 1)
        #expect(await fake.count("remove 2 volumes=true") == 1)
        #expect(await fake.count("containers") == 4)
    }
}

@MainActor
@Suite struct ContainerModelTests {
    @Test func recreateFollowsTheNewContainer() async throws {
        let fake = FakePortainer()
        await fake.set(recreatedID: "new9")
        let model = ContainerModel(env: 1, id: "old1", client: fake)
        try await model.recreate(pullImage: false)
        #expect(model.id == "new9")
        #expect(await fake.count("recreate old1 pull=false") == 1)
        #expect(await fake.count("inspect new9") == 1)
    }

    @Test func failedRenameRecreateOrRemoveReloadsTheScreen() async {
        let fake = FakePortainer()
        await fake.failActions(.notFound)
        let model = ContainerModel(env: 1, id: "gone", client: fake)
        await #expect(throws: APIError.notFound) { try await model.rename(to: "x") }
        await #expect(throws: APIError.notFound) { try await model.recreate(pullImage: true) }
        await #expect(throws: APIError.notFound) { try await model.remove(volumes: false) }
        #expect(await fake.count("inspect gone") == 3)
        let showsGone = if case .failed(.notFound, _) = model.details { true } else { false }
        #expect(showsGone)
    }

    @Test func networkRatesFromTwoReadings() async {
        let fake = FakePortainer()
        let start = Date(timeIntervalSince1970: 1000)
        await fake.queueStats(StatsSample(networkReceived: 1000, networkSent: 0, read: start))
        await fake.queueStats(StatsSample(networkReceived: 6000, networkSent: 500, read: start.addingTimeInterval(5)))
        let model = ContainerModel(env: 1, id: "a", client: fake)
        await model.refreshStats()
        #expect(model.rates == nil)
        await model.refreshStats()
        #expect(model.rates?.received == 1000)
        #expect(model.rates?.sent == 100)
    }
}

@MainActor
@Suite struct LogsModelTests {
    func line(_ second: Int, _ nanos: Int = 0, _ text: String) -> LogLine {
        LogLine(time: String(format: "2026-12-13T10:00:%02d.%09dZ", second, nanos), text: text)
    }

    private func freshDefaults() -> UserDefaults {
        let name = "logs-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func timestampsAreOnByDefault() {
        let model = LogsModel(env: 1, id: "x", client: FakePortainer(), defaults: freshDefaults())
        #expect(model.showTimestamps)
        #expect(model.tail == .last(100))
        #expect(!model.follow)
    }

    @Test func logOptionsAreRememberedForNextTime() {
        let defaults = freshDefaults()
        let first = LogsModel(env: 1, id: "x", client: FakePortainer(), defaults: defaults)
        first.tail = .all
        first.showTimestamps = false
        first.follow = true
        let next = LogsModel(env: 2, id: "y", client: FakePortainer(), defaults: defaults)
        #expect(next.tail == .all)
        #expect(!next.showTimestamps)
        #expect(next.follow)
        next.tail = .last(500)
        #expect(LogsModel(env: 1, id: "x", client: FakePortainer(), defaults: defaults).tail == .last(500))
    }

    @Test func pollAppendsOnlyNewerLines() async {
        let fake = FakePortainer()
        await fake.queueLogs([line(1, 0, "a"), line(2, 5, "b")])
        await fake.queueLogs([line(2, 5, "b"), line(2, 6, "c"), line(3, 0, "d")])
        let model = LogsModel(env: 1, id: "x", client: fake, defaults: freshDefaults())
        await model.load()
        await model.poll()
        #expect(model.lines.map(\.text) == ["a", "b", "c", "d"])
        #expect(await fake.logSinces == [nil, "2026-12-13T10:00:02.000000005Z"])
    }

    @Test func changingTailReloadsWithIt() async {
        let fake = FakePortainer()
        let model = LogsModel(env: 1, id: "x", client: fake, defaults: freshDefaults())
        model.tail = .last(500)
        await model.load()
        model.tail = .all
        await model.load()
        #expect(await fake.logTails == [.last(500), .all])
    }

    @Test func searchFiltersVisibleLines() async {
        let fake = FakePortainer()
        await fake.queueLogs([line(1, 0, "Started OK"), line(2, 0, "ERROR disk full"), line(3, 0, "error again")])
        let model = LogsModel(env: 1, id: "x", client: fake, defaults: freshDefaults())
        await model.load()
        model.search = "error"
        #expect(model.visibleLines.map(\.text) == ["ERROR disk full", "error again"])
    }

    @Test func shareTextHonoursTimestampSwitch() async {
        let fake = FakePortainer()
        await fake.queueLogs([line(1, 0, "one"), line(2, 0, "two")])
        let model = LogsModel(env: 1, id: "x", client: fake, defaults: freshDefaults())
        await model.load()
        model.showTimestamps = false
        #expect(model.shareText == "one\ntwo")
        model.showTimestamps = true
        #expect(model.shareText == "2026-12-13T10:00:01.000000000Z one\n2026-12-13T10:00:02.000000000Z two")
    }
}
