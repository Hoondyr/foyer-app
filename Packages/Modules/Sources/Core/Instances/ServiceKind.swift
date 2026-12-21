import Foundation

/// A type of service the app can talk to (Sonarr, Radarr, …). Each module declares its own.
public struct ServiceKind: Hashable, Sendable, Identifiable {
    public let id: String
    public let displayName: String
    public let systemImage: String
    public let defaultPort: Int?
    /// Web UI sections the app doesn't cover, shown in Settings.
    public let webLinks: [WebLink]
    /// Kind ids this kind attaches to as an add-on (Bazarr: Sonarr and Radarr). Empty for most.
    public let links: [String]
    /// Path under the base URL where `ping` lives, for the fallback-URL check ("" means `<base>/ping`).
    public let probePrefix: String
    /// How the server answers a reachability check (fallback URLs, Test Connection).
    public let probe: ProbeRule
    /// How its servers sign in; the server form shows the matching fields.
    public let signIn: SignIn
    /// A machine's page in the web UI, with `{id}` for the machine's key (Beszel: "system/{id}").
    public let machineLink: String?
    /// Its server form has a Machine picker, like SSH's, saved in `ServiceInstance.machine`:
    /// the machine card on Home its tiles join (Tracearr's Media tile).
    public let joinsMachine: Bool

    public init(
        id: String, displayName: String, systemImage: String, defaultPort: Int?,
        webLinks: [WebLink] = [], links: [String] = [], probePrefix: String = "",
        signIn: SignIn = .apiKey, probe: ProbeRule? = nil, machineLink: String? = nil, joinsMachine: Bool = false
    ) {
        self.id = id
        self.displayName = displayName
        self.systemImage = systemImage
        self.defaultPort = defaultPort
        self.webLinks = webLinks
        self.links = links
        self.probePrefix = probePrefix
        self.probe = probe ?? .arrPing(prefix: probePrefix)
        self.signIn = signIn
        self.machineLink = machineLink
        self.joinsMachine = joinsMachine
    }
}
