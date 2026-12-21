import Core
import Foundation

/// Every Beszel call the screens need. Models depend on this, so tests can fake it.
public protocol BeszelServicing: Sendable {
    func systems() async throws(APIError) -> [BeszelSystem]
    /// Nil when the hub has no details for the system yet.
    func details(system: String) async throws(APIError) -> SystemDetails?
    func stats(system: String, range: ChartRange, now: Date) async throws(APIError) -> [StatsRecord]
    /// The newest one-minute stats record, for drive sizes on Home.
    func latestStats(system: String) async throws(APIError) -> StatsRecord?
    func containerStats(system: String, range: ChartRange, now: Date) async throws(APIError) -> [ContainerStatsRecord]
    func containers(system: String) async throws(APIError) -> [BeszelContainer]
    func alerts(system: String) async throws(APIError) -> [BeszelAlert]
    func smartDevices(system: String) async throws(APIError) -> [SmartDevice]
    func zfsPools(system: String) async throws(APIError) -> [ZfsPool]
    /// The hub's version, for Test Connection.
    func version() async throws(APIError) -> String
}

/// Talks to a Beszel hub (a PocketBase app). Every call carries the session's token as
/// `Authorization`; the saved secret itself never goes out as a header.
public struct BeszelClient: BeszelServicing {
    let http: HTTPClient
    let connection: Connection
    let session: BeszelSession

    /// `connection.apiKey` is the saved `LoginSecret` (a login or a pasted API key).
    public init(http: HTTPClient, connection: Connection, session: BeszelSession) {
        self.http = http
        self.connection = connection
        self.session = session
    }

    public func systems() async throws(APIError) -> [BeszelSystem] {
        try await records("systems", query: [.init(name: "sort", value: "name")])
    }

    public func details(system: String) async throws(APIError) -> SystemDetails? {
        let list: [SystemDetails] = try await records("system_details", filter: Self.systemFilter(system))
        return list.first
    }

    public func stats(system: String, range: ChartRange, now: Date) async throws(APIError) -> [StatsRecord] {
        try await records("system_stats", filter: Self.rangeFilter(system: system, range: range, now: now), query: [.init(name: "sort", value: "created")])
    }

    public func latestStats(system: String) async throws(APIError) -> StatsRecord? {
        let filter = "\(Self.systemFilter(system)) && type='\(ChartRange.hour.rawValue)'"
        let items: [StatsRecord] = try await records("system_stats", filter: filter, perPage: 1, query: [.init(name: "sort", value: "-created")])
        return items.first
    }

    public func containerStats(system: String, range: ChartRange, now: Date) async throws(APIError) -> [ContainerStatsRecord] {
        try await records("container_stats", filter: Self.rangeFilter(system: system, range: range, now: now), query: [.init(name: "sort", value: "created")])
    }

    public func containers(system: String) async throws(APIError) -> [BeszelContainer] {
        try await records("containers", filter: Self.systemFilter(system), query: [.init(name: "sort", value: "name")])
    }

    public func alerts(system: String) async throws(APIError) -> [BeszelAlert] {
        try await records("alerts", filter: Self.systemFilter(system), query: [.init(name: "sort", value: "name")])
    }

    public func smartDevices(system: String) async throws(APIError) -> [SmartDevice] {
        try await records("smart_devices", filter: Self.systemFilter(system), query: [.init(name: "sort", value: "name")])
    }

    public func zfsPools(system: String) async throws(APIError) -> [ZfsPool] {
        try await records("zfs_pools", filter: Self.systemFilter(system), query: [.init(name: "sort", value: "name")])
    }

    public func version() async throws(APIError) -> String {
        struct Info: Decodable { let v: String }
        return try await send(Self.endpoint(.get, "api/beszel/info", as: Info.self)).v
    }

    // MARK: - Requests

    /// One page of up to 500 records: enough for a week of 2-hour points or an hour of 1-minute ones.
    private func records<Item: Decodable & Sendable>(_ collection: String, filter: String? = nil, perPage: Int = 500, query: [URLQueryItem] = []) async throws(APIError) -> [Item] {
        var items: [URLQueryItem] = [.init(name: "page", value: "1"), .init(name: "perPage", value: "\(perPage)"), .init(name: "skipTotal", value: "1")]
        if let filter { items.append(.init(name: "filter", value: filter)) }
        items += query
        return try await send(Self.endpoint(.get, "api/collections/\(collection)/records", query: items, as: RecordList<Item>.self)).items
    }

    /// Sends with the session's token. A login whose token has expired signs in once more and
    /// tries again; a second refusal is reported, never retried.
    func send<Response>(_ endpoint: Endpoint<Response>) async throws(APIError) -> Response {
        let bare = Connection(baseURL: connection.baseURL, apiKey: "")
        var request = endpoint
        let token = try await session.token(http: http, connection: connection)
        request.headers["Authorization"] = token
        do throws(APIError) {
            return try await http.send(request, on: bare)
        } catch {
            guard error == .unauthorized, case .password = LoginSecret.decode(connection.apiKey) else { throw error }
            await session.invalidate(token)
            request.headers["Authorization"] = try await session.token(http: http, connection: connection)
            do throws(APIError) {
                return try await http.send(request, on: bare)
            } catch {
                throw error == .unauthorized ? BeszelSession.rejected : error
            }
        }
    }

    static func endpoint<Item: Decodable & Sendable>(_ method: HTTPMethod, _ path: String, query: [URLQueryItem] = [], body: (any Encodable & Sendable)? = nil, as type: Item.Type) -> Endpoint<Item> {
        Endpoint(method: method, path: path, query: query, body: body) { data in
            try JSONDecoder.beszel.decode(Item.self, from: data)
        }
    }

    // MARK: - Filters

    static func systemFilter(_ system: String) -> String {
        "system='\(escape(system))'"
    }

    static func rangeFilter(system: String, range: ChartRange, now: Date) -> String {
        let since = PocketBaseDate.string(from: now.addingTimeInterval(-range.span))
        return "system='\(escape(system))' && type='\(range.rawValue)' && created > '\(since)'"
    }

    private static func escape(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'")
    }
}

/// PocketBase dates: `2026-12-12 21:00:00.123Z`, always UTC.
enum PocketBaseDate {
    nonisolated(unsafe) private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS'Z'"
        return formatter
    }()

    private static let lock = NSLock()

    static func string(from date: Date) -> String {
        lock.withLock { formatter.string(from: date) }
    }

    static func date(from string: String) -> Date? {
        if let date = lock.withLock({ formatter.date(from: string) }) { return date }
        // Some records carry ISO 8601 with a T, with or without fractions.
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: string) { return date }
        iso.formatOptions = [.withInternetDateTime]
        return iso.date(from: string)
    }
}

extension JSONDecoder {
    /// Reads PocketBase's dates. Beszel only; the shared `.server` decoder is untouched.
    static var beszel: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            guard let date = PocketBaseDate.date(from: text) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not a PocketBase date: \(text)")
            }
            return date
        }
        return decoder
    }
}
