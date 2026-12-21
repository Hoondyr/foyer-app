import Core
import Foundation
import LibraryManagerCore

/// Everything the Prowlarr screens need. Models depend on this protocol so tests can fake it.
public protocol ProwlarrServicing: Sendable {
    func status() async throws(APIError) -> SystemStatus
    func indexers() async throws(APIError) -> [ProwlarrIndexer]
    func indexerStatuses() async throws(APIError) -> [IndexerStatus]
    /// PUT indexer/{id} with only `enable` changed.
    func setIndexerEnabled(id: Int, _ on: Bool) async throws(APIError)
    /// Tests one indexer with its saved settings; throws the server's reason when it fails.
    func testIndexer(id: Int) async throws(APIError)
    func testAllIndexers() async throws(APIError) -> [IndexerTestResult]
    func deleteIndexer(id: Int) async throws(APIError)
    /// Searches the given indexers (every enabled one when empty) in the given categories.
    func search(query: String, categories: [Int], indexerIDs: [Int]) async throws(APIError) -> [ProwlarrRelease]
    /// Sends a result from the server's search cache to its download client.
    func grab(_ release: ProwlarrRelease) async throws(APIError)
    func history(page: Int, pageSize: Int, event: ProwlarrHistoryEvent?) async throws(APIError) -> PagedRecords<ProwlarrHistoryRecord>
    func indexerHistory(indexerID: Int, limit: Int) async throws(APIError) -> [ProwlarrHistoryRecord]
    func stats() async throws(APIError) -> IndexerStats
    func applications() async throws(APIError) -> [ProwlarrApp]
    /// Starts ApplicationIndexerSync and returns the command id.
    func syncAppIndexers() async throws(APIError) -> Int?
    func commandStatus(id: Int) async throws(APIError) -> CommandStatus
}

public struct ProwlarrClient: ProwlarrServicing {
    public let http: HTTPClient
    public let connection: Connection
    public static let version = APIVersion.v1

    public init(http: HTTPClient, connection: Connection) {
        self.http = http
        self.connection = connection
    }

    private func send<R>(_ endpoint: Endpoint<R>) async throws(APIError) -> R {
        try await http.send(endpoint, on: connection)
    }

    public func status() async throws(APIError) -> SystemStatus {
        try await send(ManagerAPI.systemStatus(version: Self.version))
    }

    public func indexers() async throws(APIError) -> [ProwlarrIndexer] { try await send(.json(.get, "api/v1/indexer")) }

    public func indexerStatuses() async throws(APIError) -> [IndexerStatus] { try await send(.json(.get, "api/v1/indexerstatus")) }

    public func setIndexerEnabled(id: Int, _ on: Bool) async throws(APIError) {
        try await http.patch("api/v1/indexer/\(id)", on: connection) { $0["enable"] = .bool(on) }
    }

    public func testIndexer(id: Int) async throws(APIError) {
        let resource = try await send(Endpoint<JSONValue>.raw(.get, "api/v1/indexer/\(id)"))
        var test = Endpoint<JSONValue>.raw(.post, "api/v1/indexer/test", body: resource)
        test.timeout = 60
        _ = try await send(test)
    }

    public func testAllIndexers() async throws(APIError) -> [IndexerTestResult] {
        var endpoint = Endpoint<[IndexerTestResult]>.json(.post, "api/v1/indexer/testall")
        // A failing indexer makes the reply a 400 that still lists every result.
        endpoint.acceptedStatuses = [400]
        endpoint.timeout = 120
        return try await send(endpoint)
    }

    public func deleteIndexer(id: Int) async throws(APIError) {
        _ = try await send(Endpoint.empty(.delete, "api/v1/indexer/\(id)"))
    }

    public func search(query: String, categories: [Int], indexerIDs: [Int]) async throws(APIError) -> [ProwlarrRelease] {
        var items = [URLQueryItem(name: "query", value: query), URLQueryItem(name: "type", value: "search")]
        items += categories.map { URLQueryItem(name: "categories", value: String($0)) }
        items += indexerIDs.map { URLQueryItem(name: "indexerIds", value: String($0)) }
        var endpoint = Endpoint<[ProwlarrRelease]>.json(.get, "api/v1/search", query: items)
        endpoint.timeout = 120
        return try await send(endpoint)
    }

    public func grab(_ release: ProwlarrRelease) async throws(APIError) {
        var endpoint = Endpoint<JSONValue>.raw(.post, "api/v1/search", body: JSONValue.object([
            "guid": .string(release.guid), "indexerId": .number(Double(release.indexerId)),
        ]))
        endpoint.timeout = 60
        _ = try await send(endpoint)
    }

    public func history(page: Int, pageSize: Int, event: ProwlarrHistoryEvent?) async throws(APIError) -> PagedRecords<ProwlarrHistoryRecord> {
        var items = [
            URLQueryItem(name: "page", value: String(page)),
            URLQueryItem(name: "pageSize", value: String(pageSize)),
            URLQueryItem(name: "sortKey", value: "date"),
            URLQueryItem(name: "sortDirection", value: "descending"),
        ]
        if let event { items.append(URLQueryItem(name: "eventType", value: String(event.filterValue))) }
        return try await send(.json(.get, "api/v1/history", query: items))
    }

    public func indexerHistory(indexerID: Int, limit: Int) async throws(APIError) -> [ProwlarrHistoryRecord] {
        try await send(.json(.get, "api/v1/history/indexer", query: [
            URLQueryItem(name: "indexerId", value: String(indexerID)),
            URLQueryItem(name: "limit", value: String(limit)),
        ]))
    }

    public func stats() async throws(APIError) -> IndexerStats { try await send(.json(.get, "api/v1/indexerstats")) }

    public func applications() async throws(APIError) -> [ProwlarrApp] { try await send(.json(.get, "api/v1/applications")) }

    public func syncAppIndexers() async throws(APIError) -> Int? {
        try await ManagerAPI.commandID(from: send(ManagerAPI.command(.object(["name": .string("ApplicationIndexerSync")]), version: Self.version)))
    }

    public func commandStatus(id: Int) async throws(APIError) -> CommandStatus {
        try await send(ManagerAPI.commandStatus(id: id, version: Self.version))
    }
}
