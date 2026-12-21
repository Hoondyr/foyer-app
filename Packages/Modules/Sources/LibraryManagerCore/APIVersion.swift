import Foundation

/// The arr API version a service speaks: Sonarr and Radarr use v3, Lidarr, Readarr and Prowlarr v1.
public enum APIVersion: String, Sendable {
    case v1, v3

    /// "api/v1" or "api/v3", with no trailing slash.
    public var prefix: String { "api/\(rawValue)" }
}
