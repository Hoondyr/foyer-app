import Foundation

/// The words the feedback banner uses for automatic searches.
public enum SearchFeedback {
    public struct Result: Equatable, Sendable {
        public let text: String
        public let isFailure: Bool

        public init(text: String, isFailure: Bool) {
            self.text = text
            self.isFailure = isFailure
        }
    }

    public static func working(for label: String) -> String { "Searching \(label)…" }

    /// `nil` means the server gave no command id to follow.
    public static func result(_ outcome: CommandOutcome?, for label: String) -> Result {
        switch outcome {
        case nil:
            return Result(text: "Search started for \(label)", isFailure: false)
        case let .finished(message):
            switch message.flatMap(grabbedCount) {
            case nil: return Result(text: "Search finished for \(label)", isFailure: false)
            case 0: return Result(text: "No suitable release found for \(label)", isFailure: true)
            case 1: return Result(text: "Found and grabbed a release for \(label)", isFailure: false)
            case let count?: return Result(text: "Found and grabbed \(count) releases for \(label)", isFailure: false)
            }
        case let .failed(message):
            return Result(text: "Search failed: \(message)", isFailure: true)
        case .stillRunning:
            return Result(text: "Still searching \(label) on the server", isFailure: false)
        }
    }

    /// Reads N from Sonarr's and Radarr's "… N reports downloaded." completion text.
    static func grabbedCount(in message: String) -> Int? {
        guard let match = message.firstMatch(of: #/(\d+) reports? downloaded/#) else { return nil }
        return Int(match.1)
    }
}
