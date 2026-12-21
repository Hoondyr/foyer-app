import Core
import Foundation
import LibraryManagerCore

public enum IndexerPrivacy: String, LenientEnum, Hashable {
    case `public`, semiPrivate, `private`, unknown

    public var title: String {
        switch self {
        case .public: "Public"
        case .semiPrivate: "Semi-Private"
        case .private: "Private"
        case .unknown: "Unknown"
        }
    }
}

/// A top-level Newznab category an indexer offers.
public struct IndexerCategory: Decodable, Hashable, Sendable {
    public let id: Int
    public let name: String?
}

/// One indexer. Only what the screens show is modelled; writes go through the raw JSON.
public struct ProwlarrIndexer: Decodable, Identifiable, Hashable, Sendable {
    public let id: Int
    public var name: String
    public var enable: Bool
    public var `protocol`: ReleaseProtocol
    public var privacy: IndexerPrivacy
    public var priority: Int
    public var language: String?
    public var added: Date?
    public var definitionName: String?
    public var categories: [IndexerCategory]
    /// From `indexerstatus`, joined by the client's caller; nil when the indexer has no failures.
    public var status: IndexerStatus?

    public init(
        id: Int, name: String, enable: Bool = true, `protocol`: ReleaseProtocol = .torrent, privacy: IndexerPrivacy = .public,
        priority: Int = 25, language: String? = nil, added: Date? = nil, definitionName: String? = nil,
        categories: [IndexerCategory] = [], status: IndexerStatus? = nil
    ) {
        self.id = id
        self.name = name
        self.enable = enable
        self.protocol = `protocol`
        self.privacy = privacy
        self.priority = priority
        self.language = language
        self.added = added
        self.definitionName = definitionName
        self.categories = categories
        self.status = status
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Indexer \(id)"
        enable = try c.decodeIfPresent(Bool.self, forKey: .enable) ?? false
        `protocol` = try c.decodeIfPresent(ReleaseProtocol.self, forKey: .protocol) ?? .unknown
        privacy = try c.decodeIfPresent(IndexerPrivacy.self, forKey: .privacy) ?? .unknown
        priority = try c.decodeIfPresent(Int.self, forKey: .priority) ?? 25
        language = try c.decodeIfPresent(String.self, forKey: .language)
        added = try? c.decodeIfPresent(Date.self, forKey: .added)
        definitionName = try c.decodeIfPresent(String.self, forKey: .definitionName)
        let capabilities = try? c.decodeIfPresent(Capabilities.self, forKey: .capabilities)
        categories = capabilities?.categories ?? []
        status = nil
    }

    private struct Capabilities: Decodable {
        let categories: [IndexerCategory]

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            categories = try c.decodeArray(IndexerCategory.self, forKey: .categories)
        }

        private enum CodingKeys: String, CodingKey { case categories }
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, enable, `protocol`, privacy, priority, language, added, definitionName, capabilities
    }
}

/// An indexer's failure record. Prowlarr skips the indexer until `disabledTill`.
public struct IndexerStatus: Decodable, Hashable, Sendable {
    public let indexerId: Int
    public let disabledTill: Date?
    public let mostRecentFailure: Date?
    public let initialFailure: Date?

    public init(indexerId: Int, disabledTill: Date?, mostRecentFailure: Date? = nil, initialFailure: Date? = nil) {
        self.indexerId = indexerId
        self.disabledTill = disabledTill
        self.mostRecentFailure = mostRecentFailure
        self.initialFailure = initialFailure
    }
}

/// One search result. Its id joins the indexer and the guid, as Prowlarr's grab cache does.
public struct ProwlarrRelease: Decodable, Identifiable, Hashable, Sendable {
    public var id: String { "\(indexerId)_\(guid)" }
    public let guid: String
    public let indexerId: Int
    public let indexer: String
    public let title: String
    public let size: Int64
    public let grabs: Int?
    public let seeders: Int?
    public let leechers: Int?
    public let `protocol`: ReleaseProtocol
    public let publishDate: Date?
    public let ageMinutes: Double?
    public let infoUrl: URL?
    public let categoryIDs: [Int]

    public init(
        guid: String, indexerId: Int, indexer: String, title: String, size: Int64 = 0, grabs: Int? = nil,
        seeders: Int? = nil, leechers: Int? = nil, `protocol`: ReleaseProtocol = .torrent, publishDate: Date? = nil,
        ageMinutes: Double? = nil, infoUrl: URL? = nil, categoryIDs: [Int] = []
    ) {
        self.guid = guid
        self.indexerId = indexerId
        self.indexer = indexer
        self.title = title
        self.size = size
        self.grabs = grabs
        self.seeders = seeders
        self.leechers = leechers
        self.protocol = `protocol`
        self.publishDate = publishDate
        self.ageMinutes = ageMinutes
        self.infoUrl = infoUrl
        self.categoryIDs = categoryIDs
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guid = try c.decode(String.self, forKey: .guid)
        indexerId = try c.decode(Int.self, forKey: .indexerId)
        indexer = try c.decodeIfPresent(String.self, forKey: .indexer) ?? ""
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        size = try c.decodeIfPresent(Int64.self, forKey: .size) ?? 0
        grabs = try c.decodeIfPresent(Int.self, forKey: .grabs)
        seeders = try c.decodeIfPresent(Int.self, forKey: .seeders)
        leechers = try c.decodeIfPresent(Int.self, forKey: .leechers)
        `protocol` = try c.decodeIfPresent(ReleaseProtocol.self, forKey: .protocol) ?? .unknown
        publishDate = try? c.decodeIfPresent(Date.self, forKey: .publishDate)
        ageMinutes = try c.decodeIfPresent(Double.self, forKey: .ageMinutes)
        infoUrl = (try? c.decodeIfPresent(String.self, forKey: .infoUrl)).flatMap { URL(string: $0) }
        categoryIDs = (try? c.decodeArray(IndexerCategory.self, forKey: .categories))?.map(\.id) ?? []
    }

    private enum CodingKeys: String, CodingKey {
        case guid, indexerId, indexer, title, size, grabs, seeders, leechers, `protocol`, publishDate, ageMinutes, infoUrl, categories
    }
}

/// What a history record was. `filterValue` is the server's enum number for the `eventType` filter.
public enum ProwlarrHistoryEvent: String, LenientEnum, Hashable, CaseIterable {
    case releaseGrabbed, indexerQuery, indexerRss, indexerAuth, indexerInfo, unknown

    public var filterValue: Int {
        switch self {
        case .unknown: 0
        case .releaseGrabbed: 1
        case .indexerQuery: 2
        case .indexerRss: 3
        case .indexerAuth: 4
        case .indexerInfo: 5
        }
    }

    public var title: String {
        switch self {
        case .releaseGrabbed: "Grabbed"
        case .indexerQuery: "Query"
        case .indexerRss: "RSS"
        case .indexerAuth: "Auth"
        case .indexerInfo: "Info"
        case .unknown: "Unknown"
        }
    }

    public var symbol: String {
        switch self {
        case .releaseGrabbed: "arrow.down.circle"
        case .indexerQuery: "magnifyingglass"
        case .indexerRss: "dot.radiowaves.up.forward"
        case .indexerAuth: "key"
        case .indexerInfo: "info.circle"
        case .unknown: "questionmark.circle"
        }
    }
}

public struct ProwlarrHistoryRecord: Decodable, Identifiable, Hashable, Sendable {
    public let id: Int
    public let indexerId: Int
    public let date: Date
    public let successful: Bool
    public let eventType: ProwlarrHistoryEvent
    public let data: [String: String]

    public init(id: Int, indexerId: Int, date: Date, successful: Bool = true, eventType: ProwlarrHistoryEvent, data: [String: String] = [:]) {
        self.id = id
        self.indexerId = indexerId
        self.date = date
        self.successful = successful
        self.eventType = eventType
        self.data = data
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        indexerId = try c.decodeIfPresent(Int.self, forKey: .indexerId) ?? 0
        date = try c.decodeIfPresent(Date.self, forKey: .date) ?? .distantPast
        successful = try c.decodeIfPresent(Bool.self, forKey: .successful) ?? true
        eventType = try c.decodeIfPresent(ProwlarrHistoryEvent.self, forKey: .eventType) ?? .unknown
        // Values are strings; anything else (a null) is dropped rather than failing the page.
        let raw: [String: JSONValue] = (try? c.decodeIfPresent([String: JSONValue].self, forKey: .data)) ?? [:]
        var data: [String: String] = [:]
        for (key, value) in raw {
            if case let .string(text) = value { data[key] = text }
        }
        self.data = data
    }

    private enum CodingKeys: String, CodingKey { case id, indexerId, date, successful, eventType, data }

    private func value(_ key: String) -> String? {
        guard let text = data[key]?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return nil }
        return text
    }

    /// The grabbed release, else the search terms, else the kind of event.
    public var title: String {
        if let grab = value("GrabTitle") { return grab }
        if let query = value("Query") { return query }
        return eventType.title
    }

    /// The app that asked (Sonarr, Radarr, Prowlarr…).
    public var sourceApp: String? { value("Source") }
    public var results: Int? { value("QueryResults").flatMap { Int($0) } }
    public var elapsedMS: Int? { value("ElapsedTime").flatMap { Int($0) } }
    public var infoURL: URL? { value("InfoUrl").flatMap(URL.init(string:)) }
}

/// The History screen's filter.
public enum ProwlarrHistoryFilter: String, CaseIterable, Sendable {
    case all, grabs, queries, rss, auth

    public var event: ProwlarrHistoryEvent? {
        switch self {
        case .all: nil
        case .grabs: .releaseGrabbed
        case .queries: .indexerQuery
        case .rss: .indexerRss
        case .auth: .indexerAuth
        }
    }

    public var title: String {
        switch self {
        case .all: "All"
        case .grabs: "Grabs"
        case .queries: "Queries"
        case .rss: "RSS"
        case .auth: "Auth"
        }
    }
}

public struct IndexerStatistic: Decodable, Identifiable, Hashable, Sendable {
    public var id: Int { indexerId }
    public let indexerId: Int
    public let indexerName: String
    public let averageResponseTime: Int
    public let averageGrabResponseTime: Int
    public let numberOfQueries: Int
    public let numberOfGrabs: Int
    public let numberOfRssQueries: Int
    public let numberOfAuthQueries: Int
    public let numberOfFailedQueries: Int
    public let numberOfFailedGrabs: Int
    public let numberOfFailedRssQueries: Int
    public let numberOfFailedAuthQueries: Int

    /// Failed queries, grabs, RSS calls and sign-ins together.
    public var failures: Int { numberOfFailedQueries + numberOfFailedGrabs + numberOfFailedRssQueries + numberOfFailedAuthQueries }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func number(_ key: CodingKeys) -> Int { (try? c.decodeIfPresent(Int.self, forKey: key)) ?? 0 }
        indexerId = try c.decode(Int.self, forKey: .indexerId)
        indexerName = try c.decodeIfPresent(String.self, forKey: .indexerName) ?? "Indexer \(indexerId)"
        averageResponseTime = number(.averageResponseTime)
        averageGrabResponseTime = number(.averageGrabResponseTime)
        numberOfQueries = number(.numberOfQueries)
        numberOfGrabs = number(.numberOfGrabs)
        numberOfRssQueries = number(.numberOfRssQueries)
        numberOfAuthQueries = number(.numberOfAuthQueries)
        numberOfFailedQueries = number(.numberOfFailedQueries)
        numberOfFailedGrabs = number(.numberOfFailedGrabs)
        numberOfFailedRssQueries = number(.numberOfFailedRssQueries)
        numberOfFailedAuthQueries = number(.numberOfFailedAuthQueries)
    }

    private enum CodingKeys: String, CodingKey {
        case indexerId, indexerName, averageResponseTime, averageGrabResponseTime, numberOfQueries, numberOfGrabs,
             numberOfRssQueries, numberOfAuthQueries, numberOfFailedQueries, numberOfFailedGrabs,
             numberOfFailedRssQueries, numberOfFailedAuthQueries
    }
}

/// Queries and grabs by one app (user agent) or one host.
public struct UsageStatistic: Hashable, Sendable {
    public let name: String
    public let queries: Int
    public let grabs: Int
}

public struct IndexerStats: Decodable, Sendable {
    public let indexers: [IndexerStatistic]
    public let userAgents: [UsageStatistic]
    public let hosts: [UsageStatistic]

    /// Busiest indexers first, then by name.
    public var rows: [IndexerStatistic] {
        indexers.sorted {
            if $0.numberOfQueries != $1.numberOfQueries { return $0.numberOfQueries > $1.numberOfQueries }
            return $0.indexerName.localizedStandardCompare($1.indexerName) == .orderedAscending
        }
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        indexers = try c.decodeArray(IndexerStatistic.self, forKey: .indexers)
        userAgents = try c.decodeArray(Usage.self, forKey: .userAgents).map { $0.statistic(name: $0.userAgent) }
        hosts = try c.decodeArray(Usage.self, forKey: .hosts).map { $0.statistic(name: $0.host) }
    }

    private struct Usage: Decodable {
        let userAgent: String?
        let host: String?
        let numberOfQueries: Int?
        let numberOfGrabs: Int?

        func statistic(name: String?) -> UsageStatistic {
            UsageStatistic(name: name ?? "Unknown", queries: numberOfQueries ?? 0, grabs: numberOfGrabs ?? 0)
        }
    }

    private enum CodingKeys: String, CodingKey { case indexers, userAgents, hosts }
}

public enum AppSyncLevel: String, LenientEnum, Hashable {
    case disabled, addOnly, fullSync, unknown

    public var title: String {
        switch self {
        case .disabled: "Disabled"
        case .addOnly: "Add and Remove Only"
        case .fullSync: "Full Sync"
        case .unknown: "Unknown"
        }
    }
}

/// An app Prowlarr syncs its indexers to.
public struct ProwlarrApp: Decodable, Identifiable, Hashable, Sendable {
    public let id: Int
    public let name: String
    public let implementationName: String?
    public let syncLevel: AppSyncLevel

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "App \(id)"
        implementationName = try c.decodeIfPresent(String.self, forKey: .implementationName)
        syncLevel = try c.decodeIfPresent(AppSyncLevel.self, forKey: .syncLevel) ?? .unknown
    }

    private enum CodingKeys: String, CodingKey { case id, name, implementationName, syncLevel }
}

/// One indexer's answer in Test All.
public struct IndexerTestResult: Decodable, Hashable, Sendable {
    public let id: Int
    public let isValid: Bool
    public let failures: [String]

    public init(id: Int, isValid: Bool, failures: [String] = []) {
        self.id = id
        self.isValid = isValid
        self.failures = failures
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        let failures = try c.decodeArray(Failure.self, forKey: .validationFailures).compactMap(\.errorMessage)
        isValid = try c.decodeIfPresent(Bool.self, forKey: .isValid) ?? failures.isEmpty
        self.failures = failures
    }

    private struct Failure: Decodable { let errorMessage: String? }
    private enum CodingKeys: String, CodingKey { case id, isValid, validationFailures }
}

extension ProwlarrHistoryRecord {
    /// History order across servers: newest first, then the higher id.
    public static let newestFirst: @Sendable (ProwlarrHistoryRecord, ProwlarrHistoryRecord) -> Bool = { a, b in
        a.date != b.date ? a.date > b.date : a.id > b.id
    }
}
