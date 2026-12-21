import Foundation
import Testing
@testable import Core

/// A machine source that answers, fails, or waits until released.
actor FakeMachineSource: MachineSource {
    var result: Result<[MachineSummary], APIError>
    private var held: CheckedContinuation<Void, Never>?
    private var holding: Bool

    init(_ result: Result<[MachineSummary], APIError>, hold: Bool = false) {
        self.result = result
        holding = hold
    }

    func machines() async throws(APIError) -> [MachineSummary] {
        if holding { await withCheckedContinuation { held = $0 } }
        return try result.get()
    }

    func release() { holding = false; held?.resume(); held = nil }
    func hold() { holding = true }
    func set(_ result: Result<[MachineSummary], APIError>) { self.result = result }
    var isHeld: Bool { held != nil }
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

private func machine(_ name: String, _ status: MachineStatus, server: ServerTag) -> MachineSummary {
    MachineSummary(id: MachineID(server: server.id, key: name), name: name, status: status, kindID: "beszel", serverName: server.name)
}

@MainActor
@Suite struct MachinesModelTests {
    let hubA = ServerTag(id: UUID(), name: "Hub A")
    let hubB = ServerTag(id: UUID(), name: "Hub B")

    @Test func mergesAndSortsDownFirst() async {
        let a = FakeMachineSource(.success([machine("nas", .up, server: hubA), machine("pi", .down, server: hubA)]))
        let b = FakeMachineSource(.success([machine("Backup", .paused, server: hubB), machine("alpha", .up, server: hubB)]))
        let model = MachinesModel(sources: [(server: hubA, source: a), (server: hubB, source: b)])
        await model.load()
        #expect(model.machines.value?.map(\.name) == ["pi", "Backup", "alpha", "nas"])
        #expect(model.failures.isEmpty)
    }

    @Test func failingSourceDoesNotHideOthers() async {
        let a = FakeMachineSource(.failure(.unreachable("down")))
        let b = FakeMachineSource(.success([machine("nas", .up, server: hubB)]))
        let model = MachinesModel(sources: [(server: hubA, source: a), (server: hubB, source: b)])
        await model.load()
        #expect(model.machines.value?.map(\.name) == ["nas"])
        #expect(model.failures == [ServerFailure(server: hubA, error: .unreachable("down"))])
    }

    @Test func everySourceFailingIsAFailedLoad() async {
        let a = FakeMachineSource(.failure(.unauthorized))
        let model = MachinesModel(sources: [(server: hubA, source: a)])
        await model.load()
        guard case .failed(.unauthorized, _) = model.machines else {
            Issue.record("expected a failed load, got \(model.machines)")
            return
        }
        #expect(model.failures.map(\.server) == [hubA])
    }

    @Test func answersCarryTheirServer() async {
        // The first source answers last; its machines must still be named for it.
        let a = FakeMachineSource(.failure(.timedOut), hold: true)
        let b = FakeMachineSource(.success([machine("nas", .up, server: hubB)]))
        let model = MachinesModel(sources: [(server: hubA, source: a), (server: hubB, source: b)])
        let load = Task { await model.load() }
        let held = await waitUntil { await a.isHeld }
        await a.release()
        await load.value
        #expect(held)
        #expect(model.failures.map(\.server) == [hubA])
        #expect(model.machines.value?.map(\.serverName) == ["Hub B"])
    }

    @Test func cancelledLoadIsNotAFailure() async {
        let a = FakeMachineSource(.success([machine("nas", .up, server: hubA)]))
        let model = MachinesModel(sources: [(server: hubA, source: a)])
        await model.load()
        await a.set(.failure(.cancelled))
        await model.load()
        #expect(model.machines.value?.map(\.name) == ["nas"])
        #expect(model.failures.isEmpty)
        guard case .loaded = model.machines else {
            Issue.record("expected the previous machines, got \(model.machines)")
            return
        }
    }

    @Test func refreshKeepsCardsWhileLoading() async {
        let a = FakeMachineSource(.success([machine("nas", .up, server: hubA)]))
        let model = MachinesModel(sources: [(server: hubA, source: a)])
        await model.load()
        await a.set(.success([machine("nas", .down, server: hubA)]))
        await a.hold()
        let refresh = Task { await model.load() }
        let held = await waitUntil { await a.isHeld }
        #expect(held)
        #expect(model.machines.value?.first?.status == .up)
        await a.release()
        await refresh.value
        #expect(model.machines.value?.first?.status == .down)
    }

    @Test func noSourcesIsAnEmptyList() async {
        let model = MachinesModel(sources: [])
        await model.load()
        #expect(model.machines.value?.isEmpty == true)
    }
}
