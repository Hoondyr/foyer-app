import Foundation

/// One upcoming release, from any service.
public struct CalendarEvent: Identifiable, Hashable, Sendable {
    public let id: String
    public let date: Date
    public let title: String
    public let subtitle: String?
    public let detail: String?
    public let poster: ImageSource?
    public let hasFile: Bool
    public let instanceID: UUID
    public let kindID: String
    /// A release day rather than a time (show no time of day).
    public let isAllDay: Bool
    /// The series or movie id on its server, so the calendar can open it.
    public let mediaID: Int?

    public init(
        id: String, date: Date, title: String, subtitle: String?, detail: String?,
        poster: ImageSource?, hasFile: Bool, instanceID: UUID, kindID: String, isAllDay: Bool = false, mediaID: Int? = nil
    ) {
        self.id = id
        self.date = date
        self.title = title
        self.subtitle = subtitle
        self.detail = detail
        self.poster = poster
        self.hasFile = hasFile
        self.instanceID = instanceID
        self.kindID = kindID
        self.isAllDay = isAllDay
        self.mediaID = mediaID
    }
}

/// A service instance that can list releases in a date range.
public protocol CalendarSource: Sendable {
    var instance: ServiceInstance { get }
    func events(in range: DateInterval) async throws(APIError) -> [CalendarEvent]
}

/// A source that failed while others succeeded.
public struct SourceFailure: Hashable, Sendable {
    public let instance: ServiceInstance
    public let error: APIError

    public init(instance: ServiceInstance, error: APIError) {
        self.instance = instance
        self.error = error
    }
}

/// The events of one local calendar day. `id` is the start of that day.
public struct CalendarDay: Identifiable, Sendable {
    public let id: Date
    public let events: [CalendarEvent]

    public init(id: Date, events: [CalendarEvent]) {
        self.id = id
        self.events = events
    }
}
