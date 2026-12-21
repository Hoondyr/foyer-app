import Core
import Foundation
import Testing
@testable import TracearrCore

@Suite struct TracearrStatusTests {
    @Test func versionAndProblems() async throws {
        let fake = FakeTracearr()
        fake.serversValue = TracearrServers(servers: [
            TracearrMediaServer(id: "1", name: "Jellyfin", status: .down),
            TracearrMediaServer(id: "2", name: "Attic", status: .down, reason: "unauthorized"),
            TracearrMediaServer(id: "3", name: "Plex", status: .up),
        ], tracearrVersion: "3.3.3")
        let status = TracearrStatus(client: fake)
        #expect(try await status.versionInfo() == ServerVersionInfo(version: "3.3.3", update: nil))
        let warnings = try await status.healthWarnings()
        #expect(warnings.map(\.message) == ["Jellyfin is down", "Attic rejected Tracearr's sign-in"])
        #expect(warnings.map(\.source) == ["TracearrMediaServer", "TracearrMediaServer"])
        #expect(warnings.map(\.type) == ["error", "error"])
    }
}
