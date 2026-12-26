import Foundation

/// A bookmark on Home's Quick Links card, usually an indexer's site.
public struct QuickLink: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var url: URL

    public init(id: UUID = UUID(), name: String, url: URL) {
        self.id = id
        self.name = name
        self.url = url
    }

    /// What the user typed, as a web address: trimmed, `https://` added when there is no
    /// scheme. Nil without a host, or for anything other than http and https.
    public static func address(from text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(where: \.isWhitespace) else { return nil }
        let withScheme = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard let url = URL(string: withScheme),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty
        else { return nil }
        return url
    }

    /// The name, or the host without `www.` when the name is blank.
    public var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        let host = url.host ?? url.absoluteString
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// The letter shown when the site's icon can't be fetched.
    public var initial: String { displayName.first.map { String($0).uppercased() } ?? "?" }

    /// A colour slot for the letter tile, the same on every launch (unlike `hashValue`).
    public var colorIndex: Int { displayName.utf8.reduce(0) { ($0 + Int($1)) % 8 } }
}

/// The user's links in their order, kept in `UserDefaults`.
public struct QuickLinkList: Codable, Equatable, Sendable {
    public static let defaultsKey = "overview.quickLinks"
    public private(set) var links: [QuickLink] {
        get { saved.items }
        set { saved.items = newValue }
    }
    private var saved = SavedList<QuickLink>()

    private enum CodingKeys: String, CodingKey {
        case saved = "links"
    }

    public init() {}

    public mutating func add(_ link: QuickLink) { links.append(link) }

    public mutating func update(_ link: QuickLink) {
        guard let index = links.firstIndex(where: { $0.id == link.id }) else { return }
        links[index] = link
    }

    public mutating func remove(id: UUID) { links.removeAll { $0.id == id } }

    /// Drops a link onto `target`'s place (or the end when `target` is nil): dragged forward
    /// it lands after the target, dragged back it lands before it, so the target always moves.
    public mutating func move(id: UUID, before target: UUID?) {
        guard id != target, let from = links.firstIndex(where: { $0.id == id }) else { return }
        let targetIndex = target.flatMap { target in links.firstIndex { $0.id == target } }
        let link = links.remove(at: from)
        guard let targetIndex else { links.append(link); return }
        links.insert(link, at: targetIndex)
    }

    public static func load(from defaults: UserDefaults) -> QuickLinkList {
        guard let data = defaults.data(forKey: defaultsKey),
              let list = try? JSONDecoder().decode(QuickLinkList.self, from: data)
        else { return QuickLinkList() }
        return list
    }

    public func save(to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.defaultsKey) }
    }
}
