import Foundation

/// One configured server. The API key is not stored here; it lives in a `SecretStore`
/// under `id.uuidString`. Add new fields as optionals so saved data keeps decoding.
public struct ServiceInstance: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var kindID: String
    public var name: String
    public var baseURL: URL
    public var isEnabled: Bool
    /// Tried when `baseURL` doesn't answer, for example a VPN or reverse-proxy address.
    public var fallbackURL: URL?
    /// Servers of other kinds this one serves, by kind id (a Bazarr server's Sonarr and Radarr).
    public var links: [String: UUID]?
    /// SSH: the card it joins, as `MachinePick.saved`.
    public var machine: String?

    public init(id: UUID = UUID(), kindID: String, name: String, baseURL: URL, isEnabled: Bool = true, fallbackURL: URL? = nil, links: [String: UUID]? = nil,
                machine: String? = nil) {
        self.id = id
        self.kindID = kindID
        self.name = name
        self.baseURL = baseURL
        self.isEnabled = isEnabled
        self.fallbackURL = fallbackURL
        self.links = links
        self.machine = machine
    }
}
