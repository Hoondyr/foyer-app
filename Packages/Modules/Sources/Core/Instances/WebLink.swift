import Foundation

/// A page of a service's own web UI, relative to the server's address.
public struct WebLink: Hashable, Sendable {
    public let title: String
    public let path: String
    public let systemImage: String

    public init(title: String, path: String, systemImage: String) {
        self.title = title
        self.path = path
        self.systemImage = systemImage
    }

    /// The page under `base`, keeping any URL base such as `/sonarr`.
    public func url(base: URL) -> URL {
        var components = URLComponents(url: base, resolvingAgainstBaseURL: false) ?? URLComponents()
        let basePath = components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path
        components.query = nil
        components.fragment = nil
        // Single-page apps such as Portainer route with "#!/…", which belongs in the fragment.
        if path.hasPrefix("#") {
            components.path = basePath + "/"
            components.fragment = String(path.dropFirst())
        } else {
            components.path = basePath + "/" + path
        }
        return components.url ?? base.appending(path: path)
    }

    /// A series or movie page, e.g. `series/the-expanse`.
    public static func media(_ kind: String, slug: String) -> WebLink {
        WebLink(title: "Open Web UI", path: "\(kind)/\(slug)", systemImage: "safari")
    }
}
