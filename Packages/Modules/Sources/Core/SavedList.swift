import Foundation

/// A saved list that survives entries this version can't read: they are left out of `items`
/// but written back on every save, so one bad entry never costs the others or itself.
public struct SavedList<Item: Codable>: Codable {
    public var items: [Item]
    private var unreadable: [JSONValue]

    public init(_ items: [Item] = []) {
        self.items = items
        unreadable = []
    }

    public init(from decoder: any Decoder) throws {
        items = []
        unreadable = []
        for entry in try decoder.singleValueContainer().decode([Entry].self) {
            switch entry {
            case let .item(item): items.append(item)
            case let .unreadable(raw): unreadable.append(raw)
            }
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(items.map(Entry.item) + unreadable.map(Entry.unreadable))
    }

    /// The list under `key`. Data that isn't a list at all is copied to `<key>.unreadable`
    /// first, since the next save replaces it.
    public static func load(from defaults: UserDefaults, key: String) -> SavedList {
        guard let data = defaults.data(forKey: key) else { return SavedList() }
        if let list = try? JSONDecoder().decode(SavedList.self, from: data) { return list }
        defaults.set(data, forKey: key + ".unreadable")
        return SavedList()
    }

    public func save(to defaults: UserDefaults, key: String) throws {
        defaults.set(try JSONEncoder().encode(self), forKey: key)
    }

    private enum Entry: Codable {
        case item(Item), unreadable(JSONValue)

        init(from decoder: any Decoder) throws {
            if let item = try? Item(from: decoder) {
                self = .item(item)
            } else {
                self = .unreadable(try JSONValue(from: decoder))
            }
        }

        func encode(to encoder: any Encoder) throws {
            switch self {
            case let .item(item): try item.encode(to: encoder)
            case let .unreadable(raw): try raw.encode(to: encoder)
            }
        }
    }
}

extension SavedList: Sendable where Item: Sendable {}
extension SavedList: Equatable where Item: Equatable {}
