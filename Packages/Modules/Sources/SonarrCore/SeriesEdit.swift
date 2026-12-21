import Core
import Foundation

/// The Edit Series form's state. Only fields that differ from the series are written back.
public struct SeriesEditDraft: Equatable, Sendable {
    public var monitored: Bool
    public var monitorNewItems: NewSeasonMonitoring
    public var qualityProfileID: Int
    public var seriesType: SeriesType
    public var seasonFolder: Bool
    public var path: String
    public var tagIDs: Set<Int>
    private let original: Series

    public init(series: Series) {
        original = series
        monitored = series.monitored
        monitorNewItems = series.monitorNewItems
        qualityProfileID = series.qualityProfileId
        seriesType = series.seriesType
        seasonFolder = series.seasonFolder
        path = series.path ?? ""
        tagIDs = Set(series.tags)
    }

    public var pathChanged: Bool { path != (original.path ?? "") }

    public var isEmpty: Bool {
        monitored == original.monitored && monitorNewItems == original.monitorNewItems
            && qualityProfileID == original.qualityProfileId && seriesType == original.seriesType
            && seasonFolder == original.seasonFolder && !pathChanged && tagIDs == Set(original.tags)
    }

    /// The server's series JSON with only the changed keys replaced.
    public func apply(to raw: JSONValue) -> JSONValue {
        var raw = raw
        if monitored != original.monitored { raw["monitored"] = .bool(monitored) }
        if monitorNewItems != original.monitorNewItems { raw["monitorNewItems"] = .string(monitorNewItems.rawValue) }
        if qualityProfileID != original.qualityProfileId { raw["qualityProfileId"] = .number(Double(qualityProfileID)) }
        if seriesType != original.seriesType { raw["seriesType"] = .string(seriesType.rawValue) }
        if seasonFolder != original.seasonFolder { raw["seasonFolder"] = .bool(seasonFolder) }
        if pathChanged { raw["path"] = .string(path) }
        if tagIDs != Set(original.tags) { raw["tags"] = .array(tagIDs.sorted().map { .number(Double($0)) }) }
        return raw
    }
}
