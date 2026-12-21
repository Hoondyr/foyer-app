/// Whether a movie has its file, as the list and the cards show it.
public enum MovieFileState: Equatable, Sendable {
    case downloaded, missing, notDownloaded, notReleased

    public init(_ movie: Movie) {
        if movie.hasFile {
            self = .downloaded
        } else if movie.isAvailable == true {
            self = movie.monitored ? .missing : .notDownloaded
        } else {
            self = .notReleased
        }
    }

    /// The one word a poster card shows.
    public var cardText: String {
        switch self {
        case .downloaded: "Downloaded"
        case .missing: "Missing"
        case .notDownloaded: "Not downloaded"
        case .notReleased: "Not released"
        }
    }
}
