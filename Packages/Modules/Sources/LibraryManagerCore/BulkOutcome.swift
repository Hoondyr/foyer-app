import Core

/// What a change sent to several servers did, for one banner.
public struct BulkOutcome: Sendable, Equatable {
    /// Items changed on the servers that succeeded.
    public var succeeded: Int
    public var failures: [ServerFailure]

    public init(succeeded: Int = 0, failures: [ServerFailure] = []) {
        self.succeeded = succeeded
        self.failures = failures
    }

    public var isFailure: Bool { !failures.isEmpty }

    /// "Updated 12 series", or "Updated 10 series. Failed on Sonarr 4K: <reason>".
    public func message(verb: String, singular: String, plural: String) -> String {
        let done = "\(verb) \(succeeded) \(succeeded == 1 ? singular : plural)"
        guard !failures.isEmpty else { return done }
        let failed = failures.map { "Failed on \($0.server.name): \($0.error.userMessage)" }.joined(separator: ". ")
        return succeeded > 0 ? "\(done). \(failed)" : failed
    }
}
