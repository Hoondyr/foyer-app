import Core
import Foundation

/// A paged list as the servers send it (history, wanted/missing…).
public struct PagedRecords<Record: Sendable>: Sendable {
    public var page: Int
    public var pageSize: Int
    public var totalRecords: Int
    public var records: [Record]

    public init(page: Int, pageSize: Int, totalRecords: Int, records: [Record]) {
        self.page = page
        self.pageSize = pageSize
        self.totalRecords = totalRecords
        self.records = records
    }
}

// Decodable only when the rows are, so a list can be paged over rows built in code too.
extension PagedRecords: Decodable where Record: Decodable {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        page = try container.decodeIfPresent(Int.self, forKey: .page) ?? 1
        pageSize = try container.decodeIfPresent(Int.self, forKey: .pageSize) ?? 0
        totalRecords = try container.decodeIfPresent(Int.self, forKey: .totalRecords) ?? 0
        records = try container.decodeArray(Record.self, forKey: .records)
    }

    private enum CodingKeys: String, CodingKey { case page, pageSize, totalRecords, records }
}

/// The parts of a history record Sonarr and Radarr share.
public struct HistoryFields: Decodable, Sendable {
    public var id: Int
    public var eventType: String
    public var sourceTitle: String
    public var date: Date
    /// nil when the record has no quality.
    public var qualityName: String?
    public var downloadID: String?
    /// The event's `data`, with null values dropped.
    public var data: [String: String]

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        eventType = try container.decodeIfPresent(String.self, forKey: .eventType) ?? "unknown"
        sourceTitle = try container.decodeIfPresent(String.self, forKey: .sourceTitle) ?? ""
        date = try container.decode(Date.self, forKey: .date)
        let quality = try? container.decodeIfPresent(NestedQuality.self, forKey: .quality)
        qualityName = quality?.quality?.name
        downloadID = try container.decodeIfPresent(String.self, forKey: .downloadId)
        let raw = (try? container.decodeIfPresent([String: JSONValue].self, forKey: .data)) ?? [:]
        data = raw.compactMapValues { value in
            switch value {
            case let .string(text): text
            case let .number(number): number.rounded() == number ? String(Int(number)) : String(number)
            case let .bool(flag): flag ? "true" : "false"
            default: nil
            }
        }
    }

    private enum CodingKeys: String, CodingKey { case id, eventType, sourceTitle, date, quality, downloadId, data }
}

/// Turns an event's `data` into readable rows.
public enum HistoryDetails {
    /// Known keys, in display order, with their labels.
    static let known: [(key: String, label: String)] = [
        ("indexer", "Indexer"),
        ("releaseGroup", "Release Group"),
        ("downloadClientName", "Download Client"),
        ("downloadClient", "Download Client"),
        ("protocol", "Protocol"),
        ("size", "Size"),
        ("age", "Age"),
        ("publishedDate", "Published"),
        ("customFormatScore", "Custom Format Score"),
        ("releaseType", "Release Type"),
        ("message", "Message"),
        ("reason", "Reason"),
        ("droppedPath", "Source Path"),
        ("importedPath", "Imported Path"),
        ("sourcePath", "Old Path"),
        ("path", "New Path"),
        ("downloadUrl", "Download URL"),
        ("nzbInfoUrl", "Info URL"),
        ("guid", "GUID"),
    ]

    static let hidden: Set<String> = ["ageHours", "ageMinutes"]

    public static func rows(_ data: [String: String]) -> [HistoryDetail] {
        let present = data.filter { !$0.value.trimmingCharacters(in: .whitespaces).isEmpty }
        var rows: [HistoryDetail] = []
        for (key, label) in known {
            guard let value = present[key] else { continue }
            // The client type only matters when the server didn't send the client's name.
            if key == "downloadClient", present["downloadClientName"] != nil { continue }
            rows.append(HistoryDetail(label: label, value: format(key, value)))
        }
        let knownKeys = Set(known.map(\.key)).union(hidden)
        let others = present
            .filter { !knownKeys.contains($0.key) }
            .map { HistoryDetail(label: humanised($0.key), value: $0.value) }
            .sorted { $0.label < $1.label }
        return rows + others
    }

    /// The indexer for a grab, the download client for anything else.
    public static func source(event: HistoryEvent, data: [String: String]) -> String? {
        let keys = event == .grabbed ? ["indexer"] : ["downloadClientName", "downloadClient"]
        return keys.lazy.compactMap { data[$0] }.first { !$0.isEmpty }
    }

    static func format(_ key: String, _ value: String) -> String {
        switch key {
        case "protocol":
            switch value.lowercased() {
            case "1", "usenet": return "Usenet"
            case "2", "torrent": return "Torrent"
            default: return value
            }
        case "size":
            return Int64(value).map { $0.formatted(.byteCount(style: .file)) } ?? value
        case "age":
            return Int(value).map { $0 == 1 ? "1 day" : "\($0) days" } ?? value
        case "publishedDate":
            return (try? Date(value, strategy: .iso8601)).map { $0.formatted(date: .abbreviated, time: .shortened) } ?? value
        case "customFormatScore":
            return Int(value).map(FileText.score) ?? value
        case "releaseType":
            return humanised(value)
        default:
            return value
        }
    }

    /// "seriesMatchType" → "Series Match Type", "SingleEpisode" → "Single Episode".
    static func humanised(_ key: String) -> String {
        var words: [String] = []
        var current = ""
        for character in key {
            if character.isUppercase, !current.isEmpty, !(current.last?.isUppercase ?? false) {
                words.append(current)
                current = ""
            }
            current.append(character)
        }
        if !current.isEmpty { words.append(current) }
        return words.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }
}

/// Builds the shared history item from a record's common fields.
public func historyItem(_ fields: HistoryFields, instance: ServiceInstance, mediaTitle: String, episode: String?, mediaID: Int?, poster: ImageSource? = nil) -> HistoryItem {
    let event = HistoryEvent(serverValue: fields.eventType, reason: fields.data["reason"])
    return HistoryItem(
        id: "\(instance.kindID)-\(instance.id.uuidString.lowercased())-h-\(fields.id)",
        serverID: fields.id,
        event: event,
        date: fields.date,
        mediaTitle: mediaTitle,
        episode: episode,
        sourceTitle: fields.sourceTitle,
        quality: fields.qualityName,
        source: HistoryDetails.source(event: event, data: fields.data),
        details: HistoryDetails.rows(fields.data),
        instanceID: instance.id,
        kindID: instance.kindID,
        mediaID: mediaID,
        poster: poster,
        downloadID: fields.downloadID
    )
}
