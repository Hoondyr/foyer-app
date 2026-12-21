import Core
import Foundation
@testable import TracearrCore

/// A Tracearr that answers from memory, for the machine source and view models.
final class FakeTracearr: TracearrServicing, @unchecked Sendable {
    private let lock = NSLock()
    private var _servers = TracearrServers(servers: [], tracearrVersion: "3.3.3")
    private var _streams: [TracearrStream] = []
    private var _today = TracearrToday(activeStreams: 0, todayPlays: 0, watchTimeHours: 0, alertsLast24h: 0, activeUsersToday: 0)
    private var _failure: APIError?
    private var _stopFailure: APIError?
    private var _pages: [String: TracearrPage<TracearrPlay>] = [:]
    private var _pageFailure: APIError?
    private var _requests: [String] = []

    var serversValue: TracearrServers { get { lock.withLock { _servers } } set { lock.withLock { _servers = newValue } } }
    var streamsValue: [TracearrStream] { get { lock.withLock { _streams } } set { lock.withLock { _streams = newValue } } }
    var todayValue: TracearrToday { get { lock.withLock { _today } } set { lock.withLock { _today = newValue } } }
    /// Every call fails with this while set.
    var failure: APIError? { get { lock.withLock { _failure } } set { lock.withLock { _failure = newValue } } }
    var stopFailure: APIError? { get { lock.withLock { _stopFailure } } set { lock.withLock { _stopFailure = newValue } } }
    /// History pages by cursor ("" for the first).
    var pages: [String: TracearrPage<TracearrPlay>] { get { lock.withLock { _pages } } set { lock.withLock { _pages = newValue } } }
    var pageFailure: APIError? { get { lock.withLock { _pageFailure } } set { lock.withLock { _pageFailure = newValue } } }
    var requests: [String] { lock.withLock { _requests } }

    private func record(_ call: String) throws(APIError) {
        let failure = lock.withLock { () -> APIError? in _requests.append(call); return _failure }
        if let failure { throw failure }
    }

    func servers() async throws(APIError) -> TracearrServers { try record("servers"); return serversValue }
    func streams() async throws(APIError) -> TracearrStreams {
        try record("streams")
        let streams = streamsValue
        return TracearrStreams(streams: streams, summary: TracearrStreamSummary(total: streams.count, transcodes: 0, directStreams: 0, directPlays: streams.count, totalBitrate: "—"))
    }
    func today(timeZone: TimeZone) async throws(APIError) -> TracearrToday { try record("today"); return todayValue }
    func history(cursor: String?, userID: String?) async throws(APIError) -> TracearrPage<TracearrPlay> {
        try record("history \(cursor ?? "") \(userID ?? "")")
        if let pageFailure { throw pageFailure }
        return pages[cursor ?? ""] ?? TracearrPage(items: [], nextCursor: nil)
    }
    func violations(cursor: String?) async throws(APIError) -> TracearrPage<TracearrViolation> {
        try record("violations \(cursor ?? "")")
        return TracearrPage(items: [], nextCursor: nil)
    }
    func violation(id: String) async throws(APIError) -> TracearrViolation {
        try record("violation \(id)")
        throw .notFound
    }
    private var _users: [TracearrUser] = []
    private var _media: TracearrMedia?
    var usersValue: [TracearrUser] { get { lock.withLock { _users } } set { lock.withLock { _users = newValue } } }
    var mediaValue: TracearrMedia? { get { lock.withLock { _media } } set { lock.withLock { _media = newValue } } }
    func users() async throws(APIError) -> [TracearrUser] { try record("users"); return usersValue }
    func media(id: String) async throws(APIError) -> TracearrMedia { try stat("media", "media \(id)", mediaValue) }
    private var _activity: TracearrActivity?
    private var _libraries: [TracearrLibrary] = []
    private var _top: [String: [TracearrTopMedia]] = [:]
    private var _userStats: TracearrUserStats?
    private var _failing: Set<String> = []
    var activityValue: TracearrActivity? { get { lock.withLock { _activity } } set { lock.withLock { _activity = newValue } } }
    var librariesValue: [TracearrLibrary] { get { lock.withLock { _libraries } } set { lock.withLock { _libraries = newValue } } }
    /// Most Watched by kind raw value ("movie", "show").
    var topValue: [String: [TracearrTopMedia]] { get { lock.withLock { _top } } set { lock.withLock { _top = newValue } } }
    var userStatsValue: TracearrUserStats? { get { lock.withLock { _userStats } } set { lock.withLock { _userStats = newValue } } }
    /// Calls by name ("activity", "libraries", "top", "userStats") that fail with `.notFound`.
    var failing: Set<String> { get { lock.withLock { _failing } } set { lock.withLock { _failing = newValue } } }

    private func stat<T>(_ name: String, _ call: String, _ value: T?) throws(APIError) -> T {
        try record(call)
        guard !failing.contains(name), let value else { throw .notFound }
        return value
    }

    func activity(period: TracearrPeriod, timeZone: TimeZone) async throws(APIError) -> TracearrActivity {
        try stat("activity", "activity \(period.rawValue)", activityValue)
    }
    func libraries() async throws(APIError) -> [TracearrLibrary] { try stat("libraries", "libraries", librariesValue) }
    func topMedia(kind: TracearrTopMedia.Kind, days: Int) async throws(APIError) -> [TracearrTopMedia] {
        try stat("top", "top \(kind.rawValue) \(days)", topValue[kind.rawValue] ?? [])
    }
    func userStats(id: String) async throws(APIError) -> TracearrUserStats { try stat("userStats", "userStats \(id)", userStatsValue) }

    func stopStream(id: String, message: String?) async throws(APIError) {
        try record("stop \(id) \(message ?? "")")
        if let stopFailure { throw stopFailure }
        streamsValue.removeAll { $0.id == id }
    }
}

enum Samples {
    static func streams() throws -> [TracearrStream] {
        try JSONDecoder.server.decode(TracearrStreams.self, from: fixture("streams")).streams
    }

    static func plays() throws -> [TracearrPlay] {
        try JSONDecoder.server.decode(TracearrPage<TracearrPlay>.self, from: fixture("history")).items
    }

    static func fixture(_ name: String) throws -> Data {
        guard let url = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try Data(contentsOf: url)
    }
}
