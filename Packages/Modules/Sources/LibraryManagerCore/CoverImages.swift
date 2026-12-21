import Core
import Foundation

public enum CoverImages {
    /// The servers keep 500 and 250 pixel tall copies of each poster (their web UIs show the
    /// 500 one). 500 is as sharp as a grid card or a list row needs on a 3x screen, at a
    /// fraction of the full poster's size.
    public static let smallHeight = 500

    /// The poster for lists, grid cards and Home: the server's 500 pixel copy, then the public
    /// one. Detail screens keep the full poster.
    public static func smallPoster(_ images: [MediaImage], connection: Connection) -> ImageSource? {
        source(images, type: .poster, connection: connection, resizedHeight: smallHeight)
    }

    /// Prefers the server's own cached copy (needs the API key header), falling back to
    /// the public remote URL, which is also tried when the cached copy fails to load (the
    /// servers hand out the local path even when their download failed). The key is only
    /// ever sent to the server's own host. With `resizedHeight`, the server's smaller copy
    /// ("poster-500.jpg", what its web UI shows) is asked for instead; the server answers
    /// with the full one when it has no smaller copy.
    public static func source(
        _ images: [MediaImage], type: CoverType, connection: Connection, version: APIVersion = .v3, resizedHeight: Int? = nil
    ) -> ImageSource? {
        guard let image = images.first(where: { $0.coverType == type }) else { return nil }
        let remote = image.remoteUrl.map { ImageSource(url: $0) }
        guard let path = image.url.map({ apiPath($0, version: version) }), !path.isEmpty,
              let url = resolve(path, against: connection.baseURL)
        else { return remote }
        let headers = sameServer(url, connection.baseURL) ? ["X-Api-Key": connection.apiKey] : [:]
        let full = ImageSource(url: url, headers: headers, fallbacks: remote.map { [$0] } ?? [])
        guard let resizedHeight, let small = resized(url, type: type, height: resizedHeight) else { return full }
        return ImageSource(url: small, headers: headers, fallbacks: full.fallbacks)
    }

    /// "…/poster.jpg?lastWrite=1" becomes "…/poster-500.jpg?lastWrite=1".
    static func resized(_ url: URL, type: CoverType, height: Int) -> URL? {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return nil }
        let name = "/\(type.rawValue).jpg"
        guard components.path.lowercased().hasSuffix(name) else { return nil }
        components.path = String(components.path.dropLast(name.count)) + "/\(type.rawValue)-\(height).jpg"
        return components.url
    }

    /// The server's own cover path ("/MediaCover/12/poster.jpg", maybe after a URL base) needs a
    /// login when the server doesn't count the phone as local, for example over a VPN. The same
    /// file under the API ("api/v3/mediacover/12/poster.jpg") accepts the API key instead.
    static func apiPath(_ path: String, version: APIVersion = .v3) -> String {
        guard URL(string: path)?.scheme == nil, let range = path.range(of: "MediaCover/", options: .caseInsensitive) else { return path }
        let rest = path[range.upperBound...]
        guard version == .v1 else { return "\(version.prefix)/mediacover/" + rest }
        // Lidarr: album covers sit under "Albums/{id}", artist covers directly under "{id}".
        if rest.lowercased().hasPrefix("albums/") { return "api/v1/mediacover/album/" + rest.dropFirst("albums/".count) }
        return "api/v1/mediacover/artist/" + rest
    }

    /// Server paths may or may not already include the URL base (`/sonarr/MediaCover/...`).
    static func resolve(_ path: String, against base: URL) -> URL? {
        if let absolute = URL(string: path), absolute.scheme != nil { return absolute }
        var basePath = base.path
        while basePath.hasSuffix("/") { basePath.removeLast() }
        if path.hasPrefix("/"), basePath.isEmpty || path.hasPrefix(basePath + "/") {
            guard var origin = URLComponents(url: base, resolvingAgainstBaseURL: true) else { return nil }
            origin.path = ""
            origin.query = nil
            origin.fragment = nil
            guard let root = origin.url else { return nil }
            return URL(string: path, relativeTo: root)?.absoluteURL
        }
        let relative = path.hasPrefix("/") ? String(path.dropFirst()) : path
        let directory = base.absoluteString.hasSuffix("/") ? base : base.appendingPathComponent("")
        return URL(string: relative, relativeTo: directory)?.absoluteURL
    }

    static func sameServer(_ url: URL, _ base: URL) -> Bool {
        url.scheme?.lowercased() == base.scheme?.lowercased()
            && url.host?.lowercased() == base.host?.lowercased()
            && url.port == base.port
    }
}
