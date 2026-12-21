import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Finds a site's icon the way a browser's speed dial does, straight from the site and never
/// through a third-party icon service.
public enum SiteIcons {
    private struct Tag {
        let rel: String
        let href: String
        let size: Int?
        let type: String
    }

    /// Icons to try, best first: touch icons (largest first), then `icon` links (largest
    /// first, no SVG), then `/apple-touch-icon.png` and `/favicon.ico` at the site's origin.
    public static func candidates(html: String, page: URL) -> [URL] {
        let tags = linkTags(in: html)
        let touch = tags.filter { $0.rel.contains("apple-touch-icon") }
            .sorted { ($0.size ?? 180) > ($1.size ?? 180) }
        let icons = tags.filter { tag in
            let words = tag.rel.split(separator: " ")
            return words.contains("icon") && !tag.rel.contains("apple-touch-icon")
                && tag.type != "image/svg+xml"
                && !(tag.href.lowercased().split(separator: "?").first ?? "").hasSuffix(".svg")
        }
        .sorted { ($0.size ?? 16) > ($1.size ?? 16) }

        var urls = (touch + icons).compactMap { URL(string: $0.href, relativeTo: page)?.absoluteURL }
        if let origin = origin(of: page) {
            urls.append(origin.appending(path: "apple-touch-icon.png"))
            urls.append(origin.appending(path: "favicon.ico"))
        }
        var seen = Set<URL>()
        return urls.filter { seen.insert($0).inserted }
    }

    /// The page's `<title>`, trimmed and with common entities decoded; nil when blank.
    public static func title(html: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: "<title[^>]*>(.*?)</title>", options: [.caseInsensitive, .dotMatchesLineSeparators]),
              let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
              let range = Range(match.range(at: 1), in: html)
        else { return nil }
        let text = decodeEntities(String(html[range])).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    private static func linkTags(in html: String) -> [Tag] {
        guard let tagRegex = try? NSRegularExpression(pattern: "<link\\b[^>]*>", options: .caseInsensitive),
              let attributeRegex = try? NSRegularExpression(
                  pattern: #"([a-zA-Z-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))"#)
        else { return [] }
        return tagRegex.matches(in: html, range: NSRange(html.startIndex..., in: html)).compactMap { match in
            guard let range = Range(match.range, in: html) else { return nil }
            let tag = String(html[range])
            var attributes: [String: String] = [:]
            for attribute in attributeRegex.matches(in: tag, range: NSRange(tag.startIndex..., in: tag)) {
                guard let nameRange = Range(attribute.range(at: 1), in: tag) else { continue }
                let value = (2...4).lazy.compactMap { Range(attribute.range(at: $0), in: tag) }.first.map { String(tag[$0]) } ?? ""
                attributes[tag[nameRange].lowercased()] = value
            }
            guard let rel = attributes["rel"]?.lowercased(), let href = attributes["href"], !href.isEmpty else { return nil }
            return Tag(rel: rel, href: decodeEntities(href), size: largestSize(attributes["sizes"]),
                       type: attributes["type"]?.lowercased() ?? "")
        }
    }

    /// "16x16 32x32" → 32; "any" or nothing → nil.
    private static func largestSize(_ sizes: String?) -> Int? {
        sizes?.lowercased().split(separator: " ").compactMap { Int($0.split(separator: "x").first ?? "") }.max()
    }

    private static func origin(of url: URL) -> URL? {
        var components = URLComponents()
        components.scheme = url.scheme
        components.host = url.host
        components.port = url.port
        return components.url
    }

    private static func decodeEntities(_ text: String) -> String {
        text.replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&#x27;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
    }
}

public struct SiteIconResult: Sendable, Equatable {
    public let image: Data?
    public let title: String?

    public init(image: Data?, title: String?) {
        self.image = image
        self.title = title
    }
}

/// Loads a link's page, then tries its icon candidates until one answers with an image.
public struct SiteIconFetcher: Sendable {
    private let session: URLSession
    private let timeout: TimeInterval
    static let maxAttempts = 6

    public init(session: URLSession = .shared, timeout: TimeInterval = 8) {
        self.session = session
        self.timeout = timeout
    }

    public func fetch(_ page: URL) async -> SiteIconResult {
        var html = ""
        var base = page
        if case let (data, response)? = await get(page), let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) {
            html = String(decoding: data.prefix(512 * 1024), as: UTF8.self)
            base = http.url ?? page
        }
        let title = SiteIcons.title(html: html)
        for candidate in SiteIcons.candidates(html: html, page: base).prefix(Self.maxAttempts) {
            if Task.isCancelled { break }
            guard case let (data, response)? = await get(candidate),
                  let http = response as? HTTPURLResponse, http.statusCode == 200,
                  let type = http.value(forHTTPHeaderField: "Content-Type")?.lowercased(),
                  type.hasPrefix("image/"), !type.hasPrefix("image/svg"),
                  !data.isEmpty
            else { continue }
            return SiteIconResult(image: data, title: title)
        }
        return SiteIconResult(image: nil, title: title)
    }

    private func get(_ url: URL) async -> (Data, URLResponse)? {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        // Some sites refuse requests that don't look like a browser.
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 27_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/27.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
        return try? await session.data(for: request)
    }
}
