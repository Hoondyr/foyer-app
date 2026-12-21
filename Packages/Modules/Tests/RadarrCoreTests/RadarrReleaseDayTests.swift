import Core
import Foundation
import TestSupport
import Testing
@testable import RadarrCore

/// Radarr sends release days as UTC midnight. They are days, not moments, so they must land
/// on the same calendar day wherever the phone is.
@Suite struct RadarrReleaseDayTests {
    let host = uniqueHost()
    let secrets = InMemorySecretStore()
    let instance: ServiceInstance

    init() {
        instance = ServiceInstance(id: UUID(), kindID: "radarr", name: "Radarr", baseURL: URL(string: "https://\(host)/")!)
    }

    @Test func releaseDayIsLocalStartOfSameDayAndAllDay() async throws {
        StubURLProtocol.route(host: host, ["GET /api/v3/calendar": .json(try fixture("calendar", in: .module))])
        try secrets.setSecret("k", for: instance.id.uuidString)
        var newYork = Calendar(identifier: .gregorian)
        newYork.timeZone = TimeZone(identifier: "America/New_York")!
        let source = RadarrCalendarSource(instance: instance, http: HTTPClient(session: StubURLProtocol.session()),
                                          connections: StaticConnectionProvider(secrets: secrets), calendar: newYork)
        let range = DateInterval(start: try Date("2026-12-01T00:00:00Z", strategy: .iso8601), duration: 31 * 86_400)
        let event = try #require(try await source.events(in: range).first { $0.subtitle == "Digital Release" })
        let parts = newYork.dateComponents([.year, .month, .day, .hour, .minute], from: event.date)
        #expect([parts.year, parts.month, parts.day, parts.hour, parts.minute] == [2026, 12, 28, 0, 0])
        #expect(event.isAllDay)
    }
}
