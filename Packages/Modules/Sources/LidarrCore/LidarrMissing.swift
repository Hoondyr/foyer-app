import Core
import Foundation
import LibraryManagerCore

extension LidarrClient {
    /// One page of monitored albums without files, newest release first, with their artist.
    public func missing(page: Int, pageSize: Int) async throws(APIError) -> PagedRecords<Album> {
        try await http.send(.json(.get, "api/v1/wanted/missing", query: [
            URLQueryItem(name: "page", value: "\(page)"), URLQueryItem(name: "pageSize", value: "\(pageSize)"),
            URLQueryItem(name: "sortKey", value: "releaseDate"), URLQueryItem(name: "sortDirection", value: "descending"),
            URLQueryItem(name: "includeArtist", value: "true"), URLQueryItem(name: "monitored", value: "true"),
        ]), on: connection)
    }

    /// Starts MissingAlbumSearch for every monitored album without files.
    public func searchAllMissing() async throws(APIError) -> Int? {
        try await ManagerAPI.commandID(from: http.send(ManagerAPI.command(.object([
            "name": .string("MissingAlbumSearch"),
        ]), version: Self.version), on: connection))
    }
}

extension Album {
    /// Missing's own order, for merging several servers: newest release first, undated albums
    /// last, then title, then id.
    public static func missingOrder(_ lhs: Album, _ rhs: Album) -> Bool {
        switch (lhs.releaseDate, rhs.releaseDate) {
        case let (left?, right?) where left != right: return left > right
        case (.some, nil): return true
        case (nil, .some): return false
        default: break
        }
        let byTitle = lhs.title.localizedStandardCompare(rhs.title)
        if byTitle != .orderedSame { return byTitle == .orderedAscending }
        return lhs.id < rhs.id
    }
}

public enum LidarrMissing {
    /// Missing albums across the ticked servers, merged in `Album.missingOrder`.
    @MainActor
    public static func list(servers: [ServerClient<any LidarrServicing>], pageSize: Int = 50) -> MissingList<Album> {
        let clients = Dictionary(servers.map { ($0.tag.id, $0.client) }, uniquingKeysWith: { first, _ in first })
        return MissingList(servers: servers.map(\.tag), pageSize: pageSize, order: Album.missingOrder) { server, page, size async throws(APIError) in
            guard let client = clients[server] else { throw .notFound }
            return try await client.missing(page: page, pageSize: size)
        }
    }

    /// "Kesha – Rainbow", or the album alone when the artist didn't come with it.
    public static func title(_ album: Album) -> String {
        guard let artist = album.artist?.artistName else { return album.title }
        return "\(artist) – \(album.title)"
    }
}
