import Core
import Foundation

/// Finds the Foyer server that is the same Radarr or Sonarr as one of Seerr's, for
/// Open in Radarr and Open in Sonarr.
public enum SeerrArrMatch {
    /// Same host (any case), port and base path as the main or fallback address. With no such
    /// server and exactly one candidate, that one; otherwise nil.
    public static func instance(for address: SeerrArrAddress?, among candidates: [ServiceInstance]) -> ServiceInstance? {
        if let address {
            let match = candidates.first { instance in
                [instance.baseURL, instance.fallbackURL].compactMap(\.self).contains { same($0, address) }
            }
            if let match { return match }
        }
        return candidates.count == 1 ? candidates[0] : nil
    }

    static func same(_ url: URL, _ address: SeerrArrAddress) -> Bool {
        guard let host = url.host?.lowercased(), host == address.hostname.lowercased() else { return false }
        let port = url.port ?? (url.scheme == "https" ? 443 : 80)
        return port == address.port && trimmed(url.path) == trimmed(address.baseUrl)
    }

    static func trimmed(_ path: String) -> String {
        path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
    }
}
