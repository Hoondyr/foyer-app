import Foundation
@testable import Core

func makeInstance(_ name: String, kind: String = "sonarr") -> ServiceInstance {
    ServiceInstance(id: UUID(), kindID: kind, name: name, baseURL: URL(string: "http://\(name.lowercased()).test/")!, isEnabled: true)
}

func makeEvent(_ title: String, at iso: String, instance: ServiceInstance) -> CalendarEvent {
    CalendarEvent(
        id: "\(instance.id)-\(title)", date: try! Date(iso, strategy: .iso8601), title: title,
        subtitle: nil, detail: nil, poster: nil, hasFile: false,
        instanceID: instance.id, kindID: instance.kindID
    )
}

func makeItem(_ title: String, _ status: ActivityStatus, timeLeft: Duration? = nil, instance: ServiceInstance) -> ActivityItem {
    ActivityItem(
        id: "\(instance.id)-\(title)", title: title, subtitle: nil, progress: 0.5, status: status,
        timeLeft: timeLeft, sizeBytes: 1_000, message: nil, instanceID: instance.id, kindID: instance.kindID
    )
}

struct FakeCalendarSource: CalendarSource {
    let instance: ServiceInstance
    var events: [CalendarEvent] = []
    var error: APIError?

    func events(in range: DateInterval) async throws(APIError) -> [CalendarEvent] {
        if let error { throw error }
        return events.filter { range.contains($0.date) }
    }
}

struct FakeActivitySource: ActivitySource {
    let instance: ServiceInstance
    var items: [ActivityItem] = []
    var error: APIError?

    func items() async throws(APIError) -> [ActivityItem] {
        if let error { throw error }
        return items
    }

    func remove(itemID: String, blocklist: Bool) async throws(APIError) {}
}

/// A scriptable history server: pages by number, an optional failure, and a page that can be held.
actor FakeHistorySource: HistorySource {
    nonisolated let instance: ServiceInstance
    var pages: [Int: HistoryPage] = [:]
    var failure: APIError?
    var holdPage: Int?
    private var held: CheckedContinuation<Void, Never>?
    private(set) var calls: [String] = []

    init(instance: ServiceInstance, pages: [Int: HistoryPage] = [:]) {
        self.instance = instance
        self.pages = pages
    }

    func set(failure: APIError?) { self.failure = failure }
    func set(pages: [Int: HistoryPage]) { self.pages = pages }
    func set(holdPage: Int?) { self.holdPage = holdPage }
    var isHolding: Bool { held != nil }
    func release() { held?.resume(); held = nil; holdPage = nil }

    func history(page: Int, pageSize: Int, filter: HistoryFilter) async throws(APIError) -> HistoryPage {
        calls.append("page \(page) \(filter.rawValue)")
        if holdPage == page {
            await withCheckedContinuation { held = $0 }
        }
        if let failure { throw failure }
        return pages[page] ?? HistoryPage(items: [], totalRecords: 0)
    }

    func markFailed(_ item: HistoryItem) async throws(APIError) {
        calls.append("failed \(item.serverID)")
        if let failure { throw failure }
    }
}

/// Polls until `condition` holds (or about a second passes), for work started in another task.
func eventually(_ condition: @Sendable () async -> Bool) async {
    for _ in 0..<200 {
        if await condition() { return }
        try? await Task.sleep(for: .milliseconds(5))
    }
}
