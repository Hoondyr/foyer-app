import Core
import Foundation
import Testing
@testable import SonarrCore

/// A load cancelled by SwiftUI (view gone, refresh restarted) is not an error.
@MainActor
@Suite struct SeriesLibraryCancellationTests {
    let fake = FakeSonarr()

    @Test func cancelledFirstLoadReturnsToIdle() async {
        await fake.set(failure: .cancelled)
        let model = SeriesLibraryModel(client: fake)
        await model.load()
        guard case .idle = model.state else { Issue.record("expected idle, got \(model.state)"); return }
    }

    @Test func cancelledRefreshKeepsLoadedList() async {
        await fake.set(series: [Series(id: 1, title: "Show")])
        let model = SeriesLibraryModel(client: fake)
        await model.load()
        await fake.set(failure: .cancelled)
        await model.load()
        guard case let .loaded(list) = model.state else { Issue.record("expected loaded, got \(model.state)"); return }
        #expect(list.map(\.item.id) == [1])
    }
}
