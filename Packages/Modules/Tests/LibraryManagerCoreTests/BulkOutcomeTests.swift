import Core
import Foundation
import Testing
@testable import LibraryManagerCore

@Suite struct BulkOutcomeTests {
    let k = ServerTag(id: UUID(), name: "Sonarr 4K")
    let a = ServerTag(id: UUID(), name: "Anime")

    @Test func allSucceeded() {
        #expect(BulkOutcome(succeeded: 12).message(verb: "Updated", singular: "series", plural: "series") == "Updated 12 series")
        #expect(BulkOutcome(succeeded: 1).message(verb: "Deleted", singular: "movie", plural: "movies") == "Deleted 1 movie")
    }

    @Test func partialFailureNamesTheServer() {
        let outcome = BulkOutcome(succeeded: 10, failures: [ServerFailure(server: k, error: .unreachable("down"))])
        #expect(outcome.isFailure)
        #expect(outcome.message(verb: "Updated", singular: "series", plural: "series")
            == "Updated 10 series. Failed on Sonarr 4K: Can't reach server")
    }

    @Test func everyServerFailed() {
        let outcome = BulkOutcome(failures: [ServerFailure(server: k, error: .unreachable("down")), ServerFailure(server: a, error: .unauthorized)])
        #expect(outcome.message(verb: "Updated", singular: "movie", plural: "movies")
            == "Failed on Sonarr 4K: Can't reach server. Failed on Anime: API key rejected")
    }
}

@Suite struct MultiServerLoadTests {
    struct Item: Identifiable, Sendable { let id: Int }
    let one = ServerTag(id: UUID(), name: "One")
    let two = ServerTag(id: UUID(), name: "Two")

    @Test func loadsEveryServerInOrder() async throws {
        let servers = [ServerClient(tag: one, client: 1), ServerClient(tag: two, client: 2)]
        let result = try await MultiServerLoad.all(servers) { (n: Int) async throws(APIError) -> [Item] in [Item(id: n * 10), Item(id: n * 10 + 1)] }
        #expect(result.items.map(\.id) == [ServedID(server: one.id, item: 10), ServedID(server: one.id, item: 11),
                                           ServedID(server: two.id, item: 20), ServedID(server: two.id, item: 21)])
        #expect(result.failures.isEmpty)
    }

    @Test func failedServerIsListed() async throws {
        let servers = [ServerClient(tag: one, client: 1), ServerClient(tag: two, client: 2)]
        let result = try await MultiServerLoad.all(servers) { (n: Int) async throws(APIError) -> [Item] in
            if n == 2 { throw .unreachable("down") }
            return [Item(id: 1)]
        }
        #expect(result.items.map(\.server) == [one])
        #expect(result.failures == [ServerFailure(server: two, error: .unreachable("down"))])
    }

    @Test func eachSplitsByServer() async {
        let servers = [ServerClient(tag: one, client: 1), ServerClient(tag: two, client: 2)]
        let ids: Set = [ServedID(server: one.id, item: 3), ServedID(server: two.id, item: 5), ServedID(server: one.id, item: 1)]
        let seen = Seen()
        let outcome = await MultiServerLoad.each(servers, ids: ids) { (n: Int, items: [Int]) async throws(APIError) in
            await seen.add("\(n):\(items)")
            if n == 2 { throw .notFound }
        }
        #expect(await seen.all.sorted() == ["1:[1, 3]", "2:[5]"])
        #expect(outcome == BulkOutcome(succeeded: 2, failures: [ServerFailure(server: two, error: .notFound)]))
    }

    actor Seen {
        var all: [String] = []
        func add(_ s: String) { all.append(s) }
    }
}
