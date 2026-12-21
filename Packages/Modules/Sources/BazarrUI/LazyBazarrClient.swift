import BazarrCore
import Core
import Foundation
import SharedUI

/// A Bazarr client that picks the server's address (main or fallback) on every call, so
/// screens can be built before the connection is known and follow a route change.
struct LazyBazarrClient: BazarrServicing {
    let instance: ServiceInstance
    let context: ServiceContext

    private func client() async throws(APIError) -> BazarrClient {
        BazarrClient(http: context.http, connection: try await context.connections.connection(for: instance))
    }

    func status() async throws(APIError) -> String { try await client().status() }
    func movie(radarrID: Int) async throws(APIError) -> BazarrSubtitleState? { try await client().movie(radarrID: radarrID) }
    func episodes(seriesID: Int) async throws(APIError) -> [BazarrEpisodeState] { try await client().episodes(seriesID: seriesID) }
    func episode(id: Int) async throws(APIError) -> BazarrEpisodeState? { try await client().episode(id: id) }
    func seriesProfileID(seriesID: Int) async throws(APIError) -> Int? { try await client().seriesProfileID(seriesID: seriesID) }
    func search(_ item: BazarrItem, language: BazarrLanguage) async throws(APIError) { try await client().search(item, language: language) }
    func searchMissing(_ item: BazarrItem) async throws(APIError) { try await client().searchMissing(item) }
    func searchMissing(seriesID: Int) async throws(APIError) { try await client().searchMissing(seriesID: seriesID) }
    func searchAllWanted(movies: Bool) async throws(APIError) { try await client().searchAllWanted(movies: movies) }
    func providers(for item: BazarrItem) async throws(APIError) -> [BazarrProviderResult] { try await client().providers(for: item) }
    func download(_ result: BazarrProviderResult, for item: BazarrItem) async throws(APIError) { try await client().download(result, for: item) }
    func delete(_ subtitle: BazarrSubtitle, of item: BazarrItem) async throws(APIError) { try await client().delete(subtitle, of: item) }
    func sync(_ subtitle: BazarrSubtitle, of item: BazarrItem) async throws(APIError) { try await client().sync(subtitle, of: item) }
    func busyJobs() async throws(APIError) -> Int { try await client().busyJobs() }
    func profiles() async throws(APIError) -> [BazarrProfile] { try await client().profiles() }
    func setProfile(_ id: Int?, for item: BazarrItem) async throws(APIError) { try await client().setProfile(id, for: item) }
    func wantedEpisodes(start: Int, length: Int) async throws(APIError) -> BazarrPage<BazarrWantedEpisode> { try await client().wantedEpisodes(start: start, length: length) }
    func wantedMovies(start: Int, length: Int) async throws(APIError) -> BazarrPage<BazarrWantedMovie> { try await client().wantedMovies(start: start, length: length) }
}

extension FeedbackCenter {
    /// A search Bazarr queues: a tick when the subtitles arrived, an X when Bazarr finished
    /// without finding them, and a short neutral note when it's still busy.
    func subtitleSearch(_ working: String, notFound: String, success: String, _ search: () async throws(APIError) -> SearchOutcome) async {
        begin(working)
        do throws(APIError) {
            switch try await search() {
            case .found: succeed(success)
            case .notFound: fail(notFound)
            case .stillSearching: stillSearching()
            }
        } catch .cancelled {
            dismiss()
        } catch .timedOut {
            stillSearching()
        } catch {
            fail(error)
        }
    }
}

extension FeedbackCenter {
    /// Neither a tick nor an X: the search goes on in Bazarr. Shown briefly, then cleared.
    func stillSearching() {
        begin("Bazarr is still searching")
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            if self?.banner?.text == "Bazarr is still searching" { self?.dismiss() }
        }
    }
}

extension EpisodeTag {
    var view: EpisodeTagView.Tag { EpisodeTagView.Tag(text: text, isMissing: isMissing) }
}
