import Core
import Foundation

/// The Edit Movie form's state. Only fields that differ from the movie are written back.
public struct MovieEditDraft: Equatable, Sendable {
    public var monitored: Bool
    /// `nil` keeps a value the app doesn't offer (such as "tba") until the user picks one.
    public var minimumAvailability: MinimumAvailability?
    public var qualityProfileID: Int
    public var path: String
    public var tagIDs: Set<Int>
    private let original: Movie

    public init(movie: Movie) {
        original = movie
        monitored = movie.monitored
        minimumAvailability = movie.minimumAvailability
        qualityProfileID = movie.qualityProfileId
        path = movie.path ?? ""
        tagIDs = Set(movie.tags)
    }

    public var pathChanged: Bool { path != (original.path ?? "") }

    private var availabilityChanged: Bool { minimumAvailability != nil && minimumAvailability != original.minimumAvailability }

    public var isEmpty: Bool {
        monitored == original.monitored && !availabilityChanged && qualityProfileID == original.qualityProfileId
            && !pathChanged && tagIDs == Set(original.tags)
    }

    /// The server's movie JSON with only the changed keys replaced.
    public func apply(to raw: JSONValue) -> JSONValue {
        var raw = raw
        if monitored != original.monitored { raw["monitored"] = .bool(monitored) }
        if availabilityChanged, let minimumAvailability { raw["minimumAvailability"] = .string(minimumAvailability.rawValue) }
        if qualityProfileID != original.qualityProfileId { raw["qualityProfileId"] = .number(Double(qualityProfileID)) }
        if pathChanged { raw["path"] = .string(path) }
        if tagIDs != Set(original.tags) { raw["tags"] = .array(tagIDs.sorted().map { .number(Double($0)) }) }
        return raw
    }
}
