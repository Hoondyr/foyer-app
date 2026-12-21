import Core
import Foundation
import Testing
import TestSupport
@testable import BeszelCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A PocketBase-shaped token whose payload carries `exp`.
func jwt(expiresAt date: Date) -> String {
    let payload = Data(#"{"id":"u1","exp":\#(Int(date.timeIntervalSince1970))}"#.utf8)
    let base64url = payload.base64EncodedString()
        .replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
    return "eyJhbGciOiJIUzI1NiJ9.\(base64url).sig"
}

@Suite struct TokenExpiryTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func tokenCloseToExpiryIsRenewed() {
        #expect(BeszelSession.expiresSoon(jwt(expiresAt: now.addingTimeInterval(60)), now: now))
        #expect(BeszelSession.expiresSoon(jwt(expiresAt: now.addingTimeInterval(-10)), now: now))
    }

    @Test func freshTokenIsKept() {
        #expect(!BeszelSession.expiresSoon(jwt(expiresAt: now.addingTimeInterval(3600)), now: now))
    }

    @Test func tokenWithoutReadableExpiryIsKept() {
        #expect(!BeszelSession.expiresSoon("eyJhbGciOiJIUzI1NiJ9.signed-in", now: now))
        #expect(!BeszelSession.expiresSoon("plain-key", now: now))
    }

    /// PocketBase treats an expired token as a guest and answers 200 with no records, so the
    /// session must renew a token about to expire before sending it.
    @Test func tokenAboutToExpireSignsInAgainBeforeSending() async throws {
        let host = uniqueHost()
        let http = HTTPClient(session: StubURLProtocol.session())
        let base = URL(string: "https://\(host)/beszel/")!
        let script = Script(dataStatuses: [])
        let systems = try fixture("systems", in: .module)
        let soon = jwt(expiresAt: Date().addingTimeInterval(30))
        StubURLProtocol.register(host: host) { request in
            if request.url?.path.hasSuffix("auth-with-password") == true {
                script.signedIn()
                return .json(Data(#"{"token":"\#(soon)"}"#.utf8))
            }
            return .json(systems)
        }
        let client = BeszelClient(
            http: http,
            connection: Connection(baseURL: base, apiKey: LoginSecret.password(email: "a@b.c", password: "pw").encoded()),
            session: BeszelSession()
        )
        _ = try await client.systems()
        _ = try await client.systems()
        #expect(script.signInCount == 2)
    }
}

@Suite struct RecordListTests {
    @Test func oneBadRecordDoesNotEmptyTheList() throws {
        let json = Data(#"{"items":[{"id":"a","name":"A"},{"name":"no id"},{"id":"c","name":"C"}]}"#.utf8)
        let list = try JSONDecoder.beszel.decode(RecordList<BeszelSystem>.self, from: json)
        #expect(list.items.map(\.id) == ["a", "c"])
    }

    @Test func replyWithoutItemsIsAnError() {
        let json = Data(#"{"message":"Something went wrong."}"#.utf8)
        #expect(throws: (any Error).self) {
            try JSONDecoder.beszel.decode(RecordList<BeszelSystem>.self, from: json)
        }
    }
}
