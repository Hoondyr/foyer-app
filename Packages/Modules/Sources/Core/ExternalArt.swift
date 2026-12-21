import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Art for music the server has none for, found on Deezer by MusicBrainz ID (never by name).
/// Inside an `ImageSource` a lookup is the URL `foyer-art://deezer/artist/{mbid}` or
/// `foyer-art://deezer/album/{release-group mbid}`; `ImageLoader` resolves it last, only after
/// every copy the server offered has failed.
public enum ExternalArt {
    public static let scheme = "foyer-art"

    public enum Ref: Hashable, Sendable {
        case artist(String)
        case album(String)

        var kind: String {
            switch self {
            case .artist: "artist"
            case .album: "album"
            }
        }

        public var mbid: String {
            switch self {
            case let .artist(id), let .album(id): id
            }
        }
    }

    public static func url(for ref: Ref) -> URL {
        URL(string: "\(scheme)://deezer/\(ref.kind)/\(ref.mbid)")!
    }

    public static func ref(from url: URL) -> Ref? {
        guard url.scheme == scheme, url.host == "deezer" else { return nil }
        let parts = url.path.split(separator: "/").map(String.init)
        guard parts.count == 2, isMBID(parts[1]) else { return nil }
        switch parts[0] {
        case "artist": return .artist(parts[1])
        case "album": return .album(parts[1])
        default: return nil
        }
    }

    /// A Deezer lookup for the item, or nil when its id isn't a MusicBrainz id: only ids are ever sent.
    public static func source(_ ref: Ref) -> ImageSource? {
        isMBID(ref.mbid) ? ImageSource(url: url(for: ref)) : nil
    }

    static func isMBID(_ value: String) -> Bool {
        value.count == 36 && value.allSatisfy { $0 == "-" || $0.isHexDigit } && value.split(separator: "-").map(\.count) == [8, 4, 4, 4, 12]
    }

    private struct Relation: Decodable { let url: Resource? }
    private struct Resource: Decodable { let resource: String? }
    private struct Entity: Decodable { let relations: [Relation]? }
    private struct Releases: Decodable { let releases: [Entity]? }

    /// The first Deezer link of the given kind ("artist" or "album") in a MusicBrainz reply:
    /// an artist lookup, or a release browse whose releases carry their links.
    static func deezerID(in data: Data, kind: String) -> Int? {
        let decoder = JSONDecoder()
        var relations = (try? decoder.decode(Entity.self, from: data))?.relations ?? []
        relations += (try? decoder.decode(Releases.self, from: data))?.releases?.flatMap { $0.relations ?? [] } ?? []
        for relation in relations {
            if let link = relation.url?.resource, let id = deezerID(link: link, kind: kind) { return id }
        }
        return nil
    }

    static func deezerID(link: String, kind: String) -> Int? {
        guard let url = URL(string: link), let host = url.host?.lowercased(),
              host == "deezer.com" || host.hasSuffix(".deezer.com") else { return nil }
        let parts = url.path.split(separator: "/").map(String.init)
        guard let index = parts.firstIndex(of: kind), index + 1 < parts.count else { return nil }
        return Int(parts[index + 1])
    }

    /// The Apple Music artist link in a MusicBrainz artist reply, as its storefront and numeric id
    /// ("https://music.apple.com/jp/artist/some-name/1612384021" gives ("jp", "1612384021")).
    static func appleArtist(in data: Data) -> (storefront: String, id: String)? {
        let relations = (try? JSONDecoder().decode(Entity.self, from: data))?.relations ?? []
        for relation in relations {
            guard let link = relation.url?.resource, let url = URL(string: link), let host = url.host?.lowercased(),
                  host == "music.apple.com" || host == "itunes.apple.com" else { continue }
            let parts = url.path.split(separator: "/").map(String.init)
            guard parts.contains("artist"), var id = parts.last else { continue }
            if id.hasPrefix("id") { id.removeFirst(2) }
            guard !id.isEmpty, id.allSatisfy(\.isNumber) else { continue }
            let storefront = parts.first.flatMap { $0.count == 2 && $0.allSatisfy(\.isLetter) ? $0.lowercased() : nil } ?? "us"
            return (storefront, id)
        }
        return nil
    }

    /// The artist picture on an Apple Music artist page: its `og:image`, asked for as a 500px square.
    /// Only Apple's image host counts, so a generic page image is never used.
    static func appleImage(inPage html: String) -> URL? {
        guard let tag = html.range(of: #"<meta property="og:image" content=""#) else { return nil }
        let rest = html[tag.upperBound...]
        guard let end = rest.firstIndex(of: "\""), var url = URL(string: String(rest[..<end])),
              url.scheme == "https", url.host?.lowercased().hasSuffix("mzstatic.com") == true,
              url.lastPathComponent.contains("x")
        else { return nil }
        url.deleteLastPathComponent()
        return url.appendingPathComponent("500x500bb.jpg")
    }

    /// The picture URL in a Deezer artist or album reply. Deezer answers items without art with a
    /// stock picture whose path has an empty hash ("…/artist//500x500…"): that counts as none.
    static func deezerImage(in data: Data, field: String) -> URL? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let text = object[field] as? String, let url = URL(string: text), url.scheme == "https",
              !url.path.contains("//")
        else { return nil }
        return url
    }
}

/// A place Foyer can find music art the server doesn't have.
public enum ArtSource: String, CaseIterable, Sendable {
    /// Apple Music's public artist page; artists only.
    case apple
    case deezer

    public var title: String {
        switch self {
        case .apple: "Apple Music"
        case .deezer: "Deezer"
        }
    }

    public var enabledKey: String { "images.art.\(rawValue)" }
    /// Which source is asked first; holds the raw value of the first one.
    public static let firstKey = "images.art.first"

    /// The sources that are on, in the chosen order (Apple Music first unless set otherwise).
    public static func active(_ defaults: UserDefaults = .standard) -> [ArtSource] {
        let first = defaults.string(forKey: firstKey).flatMap(ArtSource.init(rawValue:)) ?? .apple
        let ordered = [first] + allCases.filter { $0 != first }
        return ordered.filter { defaults.object(forKey: $0.enabledKey) as? Bool ?? true }
    }
}

/// Finds art for a MusicBrainz id: MusicBrainz's links give the Apple Music and Deezer ids, and
/// those services give the picture, asked in the order `ArtSource.active` says. Sends only ids. At most one MusicBrainz request per `gap`, as its
/// rules ask; answers are kept in `UserDefaults` (found: 30 days, none: 7 days).
public actor ExternalArtResolver {
    public static let shared = ExternalArtResolver()
    static let cacheKey = "externalArt.cache.v1"
    static let userAgent = "Foyer/1.0 (iOS)"

    private struct Entry: Codable {
        let url: URL?
        let date: Date
    }

    private let session: URLSession
    private let defaults: UserDefaults
    private let musicBrainz: URL
    private let deezer: URL
    private let appleMusic: URL
    private let gap: Duration
    private var nextSlot: ContinuousClock.Instant?
    private var cache: [String: Entry]
    private var inFlight: [ExternalArt.Ref: Task<URL?, any Error>] = [:]

    public init(
        session: URLSession = .shared, defaults: UserDefaults = .standard,
        musicBrainz: URL = URL(string: "https://musicbrainz.org/ws/2/")!,
        deezer: URL = URL(string: "https://api.deezer.com/")!,
        appleMusic: URL = URL(string: "https://music.apple.com/")!,
        gap: Duration = .milliseconds(1100)
    ) {
        self.appleMusic = appleMusic
        self.session = session
        self.defaults = defaults
        self.musicBrainz = musicBrainz
        self.deezer = deezer
        self.gap = gap
        let stored = defaults.data(forKey: Self.cacheKey).flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) }
        cache = stored ?? [:]
    }

    /// Forgets every answer, so items are looked up again (any change to the sources does this).
    public func clearCache() {
        cache = [:]
        defaults.removeObject(forKey: Self.cacheKey)
    }

    /// The picture for the item, or nil when there is none or every source is off.
    /// Throws when a service couldn't be reached, so the next try asks again.
    public func resolve(_ ref: ExternalArt.Ref) async throws -> URL? {
        guard !ArtSource.active(defaults).isEmpty, ExternalArt.isMBID(ref.mbid) else { return nil }
        let key = "\(ref.kind):\(ref.mbid)"
        if let entry = cache[key], Date().timeIntervalSince(entry.date) < (entry.url == nil ? 7 : 30) * 86_400 {
            return entry.url
        }
        if let running = inFlight[ref] { return try await running.value }
        let task = Task { try await lookUp(ref) }
        inFlight[ref] = task
        defer { inFlight[ref] = nil }
        let url = try await task.value
        cache[key] = Entry(url: url, date: Date())
        if let data = try? JSONEncoder().encode(cache) { defaults.set(data, forKey: Self.cacheKey) }
        return url
    }

    private func lookUp(_ ref: ExternalArt.Ref) async throws -> URL? {
        let lookup: URL
        switch ref {
        case let .artist(mbid):
            lookup = URL(string: "artist/\(mbid)?inc=url-rels&fmt=json", relativeTo: musicBrainz)!.absoluteURL
        case let .album(mbid):
            lookup = URL(string: "release?release-group=\(mbid)&inc=url-rels&fmt=json&limit=100", relativeTo: musicBrainz)!.absoluteURL
        }
        await waitForSlot()
        guard let links = try await get(lookup, notFoundIsEmpty: true) else { return nil }
        for source in ArtSource.active(defaults) {
            switch source {
            case .apple:
                // Artists only: Apple Music's public artist page, by the id MusicBrainz links.
                guard case .artist = ref, let apple = ExternalArt.appleArtist(in: links) else { continue }
                let page = URL(string: "\(apple.storefront)/artist/\(apple.id)", relativeTo: appleMusic)!.absoluteURL
                if let html = try await getPage(page), let found = ExternalArt.appleImage(inPage: html) { return found }
            case .deezer:
                if let id = ExternalArt.deezerID(in: links, kind: ref.kind), let found = try await deezerPicture(ref, id: id) {
                    return found
                }
            }
        }
        return nil
    }

    private func deezerPicture(_ ref: ExternalArt.Ref, id: Int) async throws -> URL? {
        let item = URL(string: "\(ref.kind)/\(id)", relativeTo: deezer)!.absoluteURL
        guard let data = try await get(item, notFoundIsEmpty: true) else { return nil }
        // Deezer reports rate limits (code 4) inside a 200 reply: retry later rather than remember "none".
        if let error = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? [String: Any],
           error["code"] as? Int == 4 {
            throw URLError(.resourceUnavailable)
        }
        return ExternalArt.deezerImage(in: data, field: ref.kind == "artist" ? "picture_big" : "cover_big")
    }

    private func getPage(_ url: URL) async throws -> String? {
        var request = URLRequest(url: url)
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        if status == 404 || status == 400 { return nil }
        guard (200..<300).contains(status) else { throw URLError(.badServerResponse) }
        return String(decoding: data, as: UTF8.self)
    }

    /// Takes the next free MusicBrainz slot before suspending, so parallel lookups queue up.
    private func waitForSlot() async {
        let now = ContinuousClock.now
        let slot = max(now, nextSlot ?? now)
        nextSlot = slot + gap
        if slot > now { try? await Task.sleep(until: slot, clock: .continuous) }
    }

    private func get(_ url: URL, notFoundIsEmpty: Bool) async throws -> Data? {
        var request = URLRequest(url: url)
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        if status == 404 || status == 400, notFoundIsEmpty { return nil }
        guard (200..<300).contains(status) else { throw URLError(.badServerResponse) }
        // Both services answer JSON objects; anything else (a bot check page, a proxy error) is a failure.
        guard (try? JSONSerialization.jsonObject(with: data)) is [String: Any] else { throw URLError(.cannotParseResponse) }
        return data
    }
}
