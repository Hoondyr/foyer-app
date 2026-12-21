import Foundation

/// How serious a health entry is, as the *arr web UI colours it.
public enum HealthLevel: Int, Sendable, Comparable {
    case notice = 1, warning = 2, error = 3

    /// The server's `type`: `ok` is not a warning; an unknown type reads as a warning.
    public init?(serverType: String) {
        switch serverType.lowercased() {
        case "ok": return nil
        case "notice": self = .notice
        case "error": self = .error
        default: self = .warning
        }
    }

    public static func < (lhs: HealthLevel, rhs: HealthLevel) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// One entry of an *arr's `health` list, read leniently.
public struct HealthEntry: Decodable, Sendable, Equatable {
    public let source: String?
    public let type: String?
    public let message: String?
    public let wikiUrl: String?

    public init(source: String?, type: String?, message: String?, wikiUrl: String? = nil) {
        self.source = source
        self.type = type
        self.message = message
        self.wikiUrl = wikiUrl
    }
}

/// A warning from an *arr's System › Status, with the web UI page where it is fixed.
public struct HealthWarning: Hashable, Sendable, Identifiable {
    public let server: ServerTag
    /// The check's class name, such as `IndexerStatusCheck`.
    public let source: String
    public let level: HealthLevel
    public let message: String
    public let wikiURL: URL?
    public var id: String { "\(server.id)|\(source)|\(message)" }

    public init(server: ServerTag, source: String, level: HealthLevel, message: String, wikiURL: URL?) {
        self.server = server
        self.source = source
        self.level = level
        self.message = message
        self.wikiURL = wikiURL
    }

    public static func from(_ entries: [HealthEntry], server: ServerTag) -> [HealthWarning] {
        entries.compactMap { entry in
            guard let message = entry.message?.trimmingCharacters(in: .whitespacesAndNewlines), !message.isEmpty,
                  let level = HealthLevel(serverType: entry.type ?? "warning")
            else { return nil }
            return HealthWarning(server: server, source: entry.source ?? "", level: level, message: message,
                                 wikiURL: entry.wikiUrl.flatMap { URL(string: $0) })
        }
    }

    /// The web UI page, relative to the server's address, where a check's warning is fixed.
    /// Covers every check in Sonarr, Radarr and Lidarr; others go to System › Status.
    /// Prowlarr (`kindID` "prowlarr") has its own pages for indexers and apps.
    public static func fixPath(source: String, kindID: String = "") -> String {
        if kindID == "prowlarr", let path = prowlarrFixPath(source: source) { return path }
        return switch source {
        case _ where source.hasPrefix("Indexer"), "RedactedGazelleCheck", "PTPOldSettingsCheck":
            "settings/indexers"
        case _ where source.hasPrefix("DownloadClient"), "RemotePathMappingCheck", "ImportMechanismCheck":
            "settings/downloadclients"
        case _ where source.hasPrefix("ImportList"):
            "settings/importlists"
        case "RootFolderCheck", "RecyclingBinCheck", "MountCheck", "NamingConfigCheck":
            "settings/mediamanagement"
        case "NotificationStatusCheck", "SlackUrlCheck":
            "settings/connect"
        case "ProxyCheck", "ApiKeyValidationCheck", "AllowedHostsCheck", "OidcConfigurationCheck",
             "PasswordResetTokenCheck", "ReleaseBranchCheck":
            "settings/general"
        case "UpdateCheck", "PackageGlobalMessageCheck":
            "system/updates"
        case "MovieCollectionRootFolderCheck":
            "collections"
        case "RemovedSeriesCheck", "RemovedMovieCheck", "RemovedArtistCheck":
            ""
        case "TracearrMediaServer":
            "settings/servers/connections"
        default:
            "system/status"
        }
    }

    /// Prowlarr warnings the app's own Prowlarr screen can deal with (indexers and app sync), which
    /// open that screen instead of the web UI. Proxies, download clients,
    /// settings and updates still open the web UI.
    public static func prowlarrOpensApp(source: String) -> Bool {
        guard let path = prowlarrFixPath(source: source) else { return false }
        return path.isEmpty || path == "settings/applications"
    }

    /// Prowlarr's indexer list is its home page; nil falls back to the shared table.
    static func prowlarrFixPath(source: String) -> String? {
        switch source {
        case "IndexerProxyStatusCheck": "settings/indexers"
        case _ where source.hasPrefix("Indexer"), "OutdatedDefinitionCheck": ""
        case _ where source.hasPrefix("Application"): "settings/applications"
        default: nil
        }
    }

    /// Errors, then warnings, then notices; then by server name and message.
    public static func sorted(_ warnings: [HealthWarning]) -> [HealthWarning] {
        warnings.sorted {
            if $0.level != $1.level { return $0.level > $1.level }
            if $0.server.name != $1.server.name { return $0.server.name < $1.server.name }
            return $0.message < $1.message
        }
    }
}
