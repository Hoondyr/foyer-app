import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Checks whether a server answers at an address.
public protocol URLProber: Sendable {
    /// True when the server answers at `baseURL` within `timeout`.
    func answers(_ baseURL: URL, timeout: Duration) async -> Bool
    /// True when the server answers `rule` at `baseURL` within `timeout`.
    func answers(_ baseURL: URL, rule: ProbeRule, timeout: Duration) async -> Bool
}

extension URLProber {
    public func answers(_ baseURL: URL) async -> Bool { await answers(baseURL, timeout: .seconds(2)) }

    /// For probers that only know `ping` (test fakes): asks the rule's folder.
    public func answers(_ baseURL: URL, rule: ProbeRule, timeout: Duration) async -> Bool {
        let folder = rule.directory
        return await answers(folder.isEmpty ? baseURL : baseURL.appending(path: folder), timeout: timeout)
    }
}

/// Asks `<baseURL>/ping` (or a kind's own `ProbeRule` path), which the servers answer without a key.
/// Only a 2xx reply with the body the rule expects counts, so a captive portal,
/// login redirect or router page that answers every path doesn't win.
public struct HTTPProber: URLProber {
    private let session: URLSession

    public init(session: URLSession = .foyer) {
        self.session = session
    }

    public func answers(_ baseURL: URL, timeout: Duration) async -> Bool {
        await check(baseURL, rule: .arrPing(), timeout: timeout).answered
    }

    public func answers(_ baseURL: URL, rule: ProbeRule, timeout: Duration) async -> Bool {
        await check(baseURL, rule: rule, timeout: timeout).answered
    }

    /// The same check as `answers`, with what happened, for showing in Test Connection.
    public func check(_ baseURL: URL, timeout: Duration) async -> ProbeResult {
        await check(baseURL, rule: .arrPing(), timeout: timeout)
    }

    /// Asks `<baseURL>/<rule.path>` and accepts only the reply the rule expects.
    public func check(_ baseURL: URL, rule: ProbeRule, timeout: Duration) async -> ProbeResult {
        if rule.expect == .tcpConnect { return await TCPProbe.check(baseURL, timeout: timeout) }
        let seconds = Double(timeout.components.seconds) + Double(timeout.components.attoseconds) / 1e18
        var request = URLRequest(url: baseURL.appending(path: rule.path), timeoutInterval: seconds)
        request.httpMethod = "GET"
        // Never a saved reply: one saved at home made the home address look reachable away from home.
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        let started = Date()
        func elapsed() -> String { String(format: "%.1f s", Date().timeIntervalSince(started)) }
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { return ProbeResult(answered: false, detail: "Not an HTTP reply") }
            guard (200..<300).contains(http.statusCode) else {
                return ProbeResult(answered: false, detail: "HTTP \(http.statusCode) from /\(rule.path)")
            }
            guard Self.accepts(data, rule.expect) else {
                return ProbeResult(answered: false, detail: "/\(rule.path) didn't return the server's reply")
            }
            return ProbeResult(answered: true, detail: "Answered in \(elapsed())")
        } catch let error as URLError {
            return ProbeResult(answered: false, detail: "URL error \(error.code.rawValue) after \(elapsed())")
        } catch {
            return ProbeResult(answered: false, detail: "\(error.localizedDescription) after \(elapsed())")
        }
    }
}

extension HTTPProber {
    static func accepts(_ data: Data, _ expect: ProbeRule.Expect) -> Bool {
        switch expect {
        case .statusOK:
            struct Ping: Decodable { let status: String }
            guard let ping = try? JSONDecoder().decode(Ping.self, from: data) else { return false }
            return ping.status.lowercased() == "ok"
        case .healthCode200:
            struct Health: Decodable { let code: Int }
            guard let health = try? JSONDecoder().decode(Health.self, from: data) else { return false }
            return health.code == 200
        case .version:
            // Portainer sends `Version`, Seerr `version`.
            struct Status: Decodable { let Version: String?; let version: String? }
            guard let status = try? JSONDecoder().decode(Status.self, from: data) else { return false }
            return !(status.Version ?? status.version ?? "").isEmpty
        case .tcpConnect:
            return false
        }
    }
}

public struct ProbeResult: Hashable, Sendable {
    public let answered: Bool
    public let detail: String

    public init(answered: Bool, detail: String) {
        self.answered = answered
        self.detail = detail
    }
}
