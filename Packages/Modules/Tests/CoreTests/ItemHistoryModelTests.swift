import Foundation
import Testing
@testable import Core

/// Hands out scripted results to an `ItemHistoryModel` and records mark-failed calls.
actor ItemHistoryScript {
    var result: Result<[HistoryItem], APIError>
    private(set) var loads = 0
    private(set) var marked: [Int] = []

    init(_ result: Result<[HistoryItem], APIError>) { self.result = result }
    func set(_ result: Result<[HistoryItem], APIError>) { self.result = result }

    func load() throws(APIError) -> [HistoryItem] {
        loads += 1
        return try result.get()
    }

    func mark(_ item: HistoryItem) { marked.append(item.serverID) }
}

@MainActor
@Suite struct ItemHistoryModelTests {
    let instance = makeInstance("A")

    func model(_ script: ItemHistoryScript) -> ItemHistoryModel {
        ItemHistoryModel(
            load: { () async throws(APIError) -> [HistoryItem] in try await script.load() },
            markFailed: { item in await script.mark(item) }
        )
    }

    @Test func sortsNewestFirstAndPreviewsFive() async {
        let items = [3.0, 1, 6, 0, 2, 5, 4].enumerated().map { makeHistoryItem(instance, $0.offset, daysAgo: $0.element) }
        let model = model(ItemHistoryScript(.success(items)))
        await model.load()
        #expect(model.state.value?.map(\.serverID) == [3, 1, 4, 0, 6, 5, 2])
        #expect(model.preview.map(\.serverID) == [3, 1, 4, 0, 6])
        #expect(model.hasMoreThanPreview)
    }

    @Test func fiveOrFewerHasNoShowAll() async {
        let items = (0..<5).map { makeHistoryItem(instance, $0, daysAgo: Double($0)) }
        let model = model(ItemHistoryScript(.success(items)))
        await model.load()
        #expect(model.preview.count == 5)
        #expect(!model.hasMoreThanPreview)
    }

    @Test func failedLoadKeepsPrevious() async {
        let script = ItemHistoryScript(.success([makeHistoryItem(instance, 1, daysAgo: 1)]))
        let model = model(script)
        await model.load()
        await script.set(.failure(.unauthorized))
        await model.load()
        guard case let .failed(error, previous) = model.state else {
            Issue.record("expected failed, got \(model.state)")
            return
        }
        #expect(error == .unauthorized)
        #expect(previous?.map(\.serverID) == [1])
    }

    @Test func markFailedReloads() async throws {
        let item = makeHistoryItem(instance, 7, daysAgo: 1)
        let script = ItemHistoryScript(.success([item]))
        let model = model(script)
        await model.load()
        try await model.markFailed(item)
        #expect(await script.marked == [7])
        #expect(await script.loads == 2)
    }

    @Test func markFailedSkipsNonGrabs() async throws {
        let item = makeHistoryItem(instance, 7, daysAgo: 1, event: .imported)
        let script = ItemHistoryScript(.success([item]))
        let model = model(script)
        await model.load()
        try await model.markFailed(item)
        #expect(await script.marked.isEmpty)
        #expect(await script.loads == 1)
    }
}
