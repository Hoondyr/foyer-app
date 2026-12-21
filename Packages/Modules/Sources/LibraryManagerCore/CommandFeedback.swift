import Foundation

/// The words the feedback banner uses while a server command runs and when it ends.
public struct CommandFeedback: Sendable {
    public let working: String
    private let resolve: @Sendable (CommandOutcome?) -> SearchFeedback.Result

    public init(working: String, result: @escaping @Sendable (CommandOutcome?) -> SearchFeedback.Result) {
        self.working = working
        resolve = result
    }

    /// `nil` means the server gave no command id to follow.
    public func result(_ outcome: CommandOutcome?) -> SearchFeedback.Result { resolve(outcome) }

    public static func search(_ label: String) -> CommandFeedback {
        CommandFeedback(working: SearchFeedback.working(for: label)) { SearchFeedback.result($0, for: label) }
    }

    public static func rename(_ label: String) -> CommandFeedback {
        simple(working: "Renaming files for \(label)…", started: "Rename started for \(label)", finished: "Renamed files for \(label)",
               failed: "Rename failed", stillRunning: "Still renaming files for \(label) on the server")
    }

    public static func refresh(_ label: String) -> CommandFeedback {
        simple(working: "Refreshing \(label)…", started: "Refresh started for \(label)", finished: "Refreshed \(label)",
               failed: "Refresh failed", stillRunning: "Still refreshing \(label) on the server")
    }

    /// Import Automatically from a folder on the server.
    public static func automaticImport(_ folder: String) -> CommandFeedback {
        simple(working: "Importing from \(folder)…", started: "Import started for \(folder)", finished: "Imported from \(folder)",
               failed: "Import failed", stillRunning: "Still importing from \(folder) on the server")
    }

    private static func simple(working: String, started: String, finished: String, failed: String, stillRunning: String) -> CommandFeedback {
        CommandFeedback(working: working) { outcome in
            switch outcome {
            case nil: SearchFeedback.Result(text: started, isFailure: false)
            case .finished: SearchFeedback.Result(text: finished, isFailure: false)
            case let .failed(message): SearchFeedback.Result(text: "\(failed): \(message)", isFailure: true)
            case .stillRunning: SearchFeedback.Result(text: stillRunning, isFailure: false)
            }
        }
    }
}
