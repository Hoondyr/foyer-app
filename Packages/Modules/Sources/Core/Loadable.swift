import Foundation

/// The state of something loaded from a server. Loading and failure keep the previous
/// value so screens can keep showing it while refreshing or after a failed refresh.
public enum Loadable<Value: Sendable>: Sendable {
    case idle
    case loading(previous: Value?)
    case loaded(Value)
    case failed(APIError, previous: Value?)

    /// The state to go back to when a load was cancelled: the last value, or `.idle`.
    public static func restoring(_ previous: Value?) -> Loadable {
        previous.map { .loaded($0) } ?? .idle
    }

    public var value: Value? {
        switch self {
        case .idle: nil
        case let .loading(previous): previous
        case let .loaded(value): value
        case let .failed(_, previous): previous
        }
    }
}
