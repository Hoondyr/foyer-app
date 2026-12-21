import Core
import Foundation
import Observation

/// App-wide action feedback: one banner at a time plus a haptic for each event.
@MainActor
@Observable
public final class FeedbackCenter {
    public enum Style: Equatable, Sendable { case working, success, failure }

    public struct Banner: Equatable, Sendable {
        public let id: Int
        public let text: String
        public let style: Style
    }

    public enum Haptic: Equatable, Sendable { case tap, success, failure, selection }

    public private(set) var banner: Banner?
    /// The latest haptic. `hapticCount` changes on every event so repeats still fire.
    public private(set) var haptic: Haptic?
    public private(set) var hapticCount = 0

    @ObservationIgnored private let dismissDelay: Duration?
    @ObservationIgnored private var nextID = 0

    /// `dismissDelay` is how long a finished banner stays up; `nil` keeps it until replaced.
    public init(dismissDelay: Duration? = .seconds(3)) {
        self.dismissDelay = dismissDelay
    }

    public func tap() { play(.tap) }
    public func selection() { play(.selection) }

    /// Shows a working banner (with a spinner) and a light tap.
    public func begin(_ text: String) {
        show(text, .working)
        play(.tap)
    }

    public func succeed(_ text: String) {
        show(text, .success)
        play(.success)
    }

    public func fail(_ text: String) {
        show(text, .failure)
        play(.failure)
    }

    public func fail(_ error: APIError) { fail(error.userMessage) }

    public func dismiss() { banner = nil }

    /// Runs an action between a working banner and its result. Returns whether it succeeded.
    @discardableResult
    public func run(_ working: String, success: String, _ action: () async throws(APIError) -> Void) async -> Bool {
        begin(working)
        do throws(APIError) {
            try await action()
            succeed(success)
            return true
        } catch {
            if error != .cancelled { fail(error) } else { dismiss() }
            return false
        }
    }

    private func play(_ event: Haptic) {
        haptic = event
        hapticCount += 1
    }

    private func show(_ text: String, _ style: Style) {
        nextID += 1
        let id = nextID
        banner = Banner(id: id, text: text, style: style)
        guard style != .working, let dismissDelay else { return }
        Task { [weak self] in
            try? await Task.sleep(for: dismissDelay)
            guard let self, self.banner?.id == id else { return }
            self.banner = nil
        }
    }
}
