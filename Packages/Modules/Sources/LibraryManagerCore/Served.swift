import Core
import Foundation

/// Which item on which server. The same show on two servers has two of these.
public struct ServedID: Hashable, Sendable {
    public let server: UUID
    public let item: Int

    public init(server: UUID, item: Int) {
        self.server = server
        self.item = item
    }
}

/// A library item with the server it came from.
public struct Served<Item: Identifiable & Sendable>: Identifiable, Sendable where Item.ID == Int {
    public let server: ServerTag
    public var item: Item

    public init(server: ServerTag, item: Item) {
        self.server = server
        self.item = item
    }

    public var id: ServedID { ServedID(server: server.id, item: item.id) }
}

/// One ticked server's client.
public struct ServerClient<Client: Sendable>: Sendable {
    public let tag: ServerTag
    public let client: Client

    public init(tag: ServerTag, client: Client) {
        self.tag = tag
        self.client = client
    }
}

/// Which items on the ticked servers have anything in the download queue, for the Library's purple
/// "downloading" look, with how many new pieces (such as episodes without a file yet) each is getting.
/// Servers are asked together; one that doesn't answer adds nothing.
public func queuedItems<Client: Sendable, Record>(
    on servers: [ServerClient<Client>],
    queue: @escaping @Sendable (Client) async throws(APIError) -> [Record],
    item: @escaping @Sendable (Record) -> Int?,
    newPiece: @escaping @Sendable (Record) -> Int? = { _ in nil }
) async -> [ServedID: Int] {
    await withTaskGroup(of: [ServedID: Set<Int>].self) { group in
        for server in servers {
            group.addTask {
                let records: [Record]
                do { records = try await queue(server.client) } catch { return [:] }
                var pieces: [ServedID: Set<Int>] = [:]
                for record in records {
                    guard let id = item(record) else { continue }
                    let key = ServedID(server: server.tag.id, item: id)
                    pieces[key, default: []].formUnion([newPiece(record)].compactMap { $0 })
                }
                return pieces
            }
        }
        var all: [ServedID: Int] = [:]
        for await batch in group {
            for (key, pieces) in batch { all[key] = pieces.count }
        }
        return all
    }
}
