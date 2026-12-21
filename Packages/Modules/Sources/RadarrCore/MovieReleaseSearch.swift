import Core
import Foundation
import LibraryManagerCore

/// Interactive search for one movie.
public struct MovieReleaseSearch: ReleaseSearching {
    public let client: any RadarrServicing
    public let movie: Movie

    public init(client: any RadarrServicing, movie: Movie) {
        self.client = client
        self.movie = movie
    }

    public var title: String { movie.title }
    public var runtimeMinutes: Int? { movie.runtime }
    public func search() async throws(APIError) -> [Release] { try await client.releases(movieID: movie.id) }
    public func grab(_ release: Release) async throws(APIError) { try await client.grab(release) }
}
