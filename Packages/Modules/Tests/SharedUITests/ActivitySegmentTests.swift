import Core
import Foundation
import SwiftUI
import Testing
@testable import SharedUI

@MainActor
private struct SegmentModule: ServiceModule {
    let kind: ServiceKind
    let order: Int

    func librarySection(for instances: [ServiceInstance], context: ServiceContext) -> LibrarySection? { nil }
    func calendarSource(for instance: ServiceInstance, context: ServiceContext) -> (any CalendarSource)? { nil }
    func activitySource(for instance: ServiceInstance, context: ServiceContext) -> (any ActivitySource)? { nil }
    func testConnection(baseURL: URL, apiKey: String, context: ServiceContext) async throws(APIError) -> String { "1.0" }

    func activitySegments(for instances: [ServiceInstance], context: ServiceContext) -> [ActivitySegment] {
        [ActivitySegment(id: "\(kind.id).list", title: kind.displayName, systemImage: "circle", order: order) { $0 }]
    }
}

@MainActor
@Suite struct ActivitySegmentTests {
    static let later = ServiceKind(id: "later", displayName: "Later", systemImage: "circle", defaultPort: 1)
    static let sooner = ServiceKind(id: "sooner", displayName: "Sooner", systemImage: "circle", defaultPort: 2)

    func instance(_ kind: ServiceKind) -> ServiceInstance {
        ServiceInstance(kindID: kind.id, name: kind.displayName, baseURL: URL(string: "http://h.test")!)
    }

    @Test func segmentsFollowOrderAndNeedAServer() {
        let registry = ServiceRegistry(modules: [SegmentModule(kind: Self.later, order: 400), SegmentModule(kind: Self.sooner, order: 300)])
        let context = ServiceContext(http: HTTPClient(), connections: StaticConnectionProvider(secrets: InMemorySecretStore()))
        #expect(registry.activitySegments(instances: [instance(Self.later), instance(Self.sooner)], context: context).map(\.id) == ["sooner.list", "later.list"])
        #expect(registry.activitySegments(instances: [instance(Self.later)], context: context).map(\.id) == ["later.list"])
    }

    @Test func savedSwitchFallsBackToQueue() {
        let extra = ActivitySegment(id: "sooner.list", title: "Sooner", systemImage: "circle", order: 300) { $0 }
        #expect(ActivityScreen.resolve("history", extras: []) == "history")
        #expect(ActivityScreen.resolve("sooner.list", extras: [extra]) == "sooner.list")
        #expect(ActivityScreen.resolve("sooner.list", extras: []) == "queue")
    }
}
