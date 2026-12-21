import Core
import Foundation

/// Loading and changing several servers at once.
///
/// Each server's task returns its own server tag with its answer; nothing is matched back up
/// by position afterwards. The optimised (Release) build paired answers with the wrong server
/// when they were matched by index, so every item showed as the first server's (12b).
public enum MultiServerLoad {
    /// One server's answer, carried with that server.
    public struct Answer<Value: Sendable>: Sendable {
        let position: Int
        public let server: ServerTag
        public let result: Result<Value, APIError>
    }

    /// Runs `call` for every server at the same time; answers come back in server order.
    public static func perServer<Client: Sendable, Value: Sendable>(
        _ servers: [ServerClient<Client>],
        _ call: @escaping @Sendable (ServerClient<Client>) async throws(APIError) -> Value
    ) async -> [Answer<Value>] {
        await withTaskGroup(of: Answer<Value>.self) { group in
            for position in servers.indices {
                let server = servers[position]
                group.addTask { [server, position] in
                    let result: Result<Value, APIError>
                    do {
                        result = .success(try await call(server))
                    } catch let error as APIError {
                        result = .failure(error)
                    } catch {
                        result = .failure(.cancelled)
                    }
                    return Answer(position: position, server: server.tag, result: result)
                }
            }
            var answers: [Answer<Value>] = []
            for await answer in group { answers.append(answer) }
            answers.sort { $0.position < $1.position }
            return answers
        }
    }

    /// Asks every server at the same time. Items come back in server order, each tagged with
    /// its server; servers that failed are listed instead. A cancelled load throws `.cancelled`.
    public static func all<Client: Sendable, Item: Identifiable & Sendable>(
        _ servers: [ServerClient<Client>],
        _ call: @escaping @Sendable (Client) async throws(APIError) -> [Item]
    ) async throws(APIError) -> (items: [Served<Item>], failures: [ServerFailure]) where Item.ID == Int {
        let answers = await perServer(servers) { (server: ServerClient<Client>) async throws(APIError) -> [Served<Item>] in
            let tag = server.tag
            return try await call(server.client).map { Served(server: tag, item: $0) }
        }
        var items: [Served<Item>] = []
        var failures: [ServerFailure] = []
        for answer in answers {
            switch answer.result {
            case let .success(list): items += list
            case let .failure(error):
                if error == .cancelled { throw .cancelled }
                failures.append(ServerFailure(server: answer.server, error: error))
            }
        }
        if Task.isCancelled { throw .cancelled }
        return (items, failures)
    }

    /// Sends one change per server for the ids picked on it, all at once.
    public static func each<Client: Sendable>(
        _ servers: [ServerClient<Client>],
        ids: Set<ServedID>,
        _ call: @escaping @Sendable (Client, [Int]) async throws(APIError) -> Void
    ) async -> BulkOutcome {
        let picked = servers.filter { server in ids.contains { $0.server == server.tag.id } }
        let answers = await perServer(picked) { (server: ServerClient<Client>) async throws(APIError) -> Int in
            let items = ids.filter { $0.server == server.tag.id }.map(\.item).sorted()
            try await call(server.client, items)
            return items.count
        }
        var outcome = BulkOutcome()
        for answer in answers {
            switch answer.result {
            case let .success(count): outcome.succeeded += count
            case let .failure(error): outcome.failures.append(ServerFailure(server: answer.server, error: error))
            }
        }
        return outcome
    }
}
