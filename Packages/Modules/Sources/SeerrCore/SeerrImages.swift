import Core
import Foundation

/// Posters and backdrops through Seerr's own image proxy first, then straight from TMDB when
/// the proxy has none. From Seerr
/// 3.5.2 the proxy needs Settings > General > Enable Image Caching.
public enum SeerrImages {
    static let posterSize = "w300_and_h450_face"
    static let backdropSize = "w1920_and_h800_multi_faces"
    static let profileSize = "w185"

    public static func poster(_ path: String?, base: URL) -> ImageSource? {
        image(path, size: posterSize, base: base)
    }

    public static func backdrop(_ path: String?, base: URL) -> ImageSource? {
        image(path, size: backdropSize, base: base)
    }

    /// A cast member's photo.
    public static func profile(_ path: String?, base: URL) -> ImageSource? {
        image(path, size: profileSize, base: base)
    }

    static func image(_ path: String?, size: String, base: URL) -> ImageSource? {
        guard let path, !path.isEmpty else { return nil }
        let file = path.hasPrefix("/") ? String(path.dropFirst()) : path
        var root = base.absoluteString
        if !root.hasSuffix("/") { root += "/" }
        guard let url = URL(string: root + "imageproxy/tmdb/t/p/\(size)/\(file)"),
              let tmdb = URL(string: "https://image.tmdb.org/t/p/\(size)/\(file)") else { return nil }
        return ImageSource(url: url, fallbacks: [ImageSource(url: tmdb)])
    }
}

/// The hint shown when Seerr's image proxy is off.
public enum SeerrImageHint {
    public static let text = "Turn on Enable Image Caching in Seerr's Settings > General to see posters."
}
