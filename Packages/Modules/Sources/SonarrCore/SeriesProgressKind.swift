import Foundation

/// Which colour Sonarr gives a series progress bar: green when an ended series is complete,
/// blue when a continuing one is, red when monitored episodes are missing, orange when unmonitored.
public enum SeriesProgressKind: Equatable, Sendable {
    case completeEnded, completeContinuing, missing, unmonitored

    public init(files: Int, total: Int, status: SeriesStatus, monitored: Bool) {
        if files >= total {
            self = status == .ended ? .completeEnded : .completeContinuing
        } else {
            self = monitored ? .missing : .unmonitored
        }
    }
}
