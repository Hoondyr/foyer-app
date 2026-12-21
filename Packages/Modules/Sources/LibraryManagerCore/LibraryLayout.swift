/// How a library shows its items: rows, or poster cards in a grid. Saved by its raw value.
public enum LibraryLayout: String, CaseIterable, Sendable {
    case list, grid

    public var title: String {
        switch self {
        case .list: "List"
        case .grid: "Grid"
        }
    }

    public var systemImage: String {
        switch self {
        case .list: "list.bullet"
        case .grid: "square.grid.3x2"
        }
    }
}
