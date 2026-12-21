import Core
import Foundation
import LibraryManagerCore
import TestSupport
import Testing
@testable import LidarrCore

@Suite struct LidarrSourcesTests {
    let host = uniqueHost()
    let secrets = InMemorySecretStore()
    var instance: ServiceInstance {
        ServiceInstance(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, kindID: "lidarr", name: "Lidarr",
                        baseURL: URL(string: "https://\(host)/")!)
    }
    var http: HTTPClient { HTTPClient(session: StubURLProtocol.session()) }
    var connections: StaticConnectionProvider {
        try! secrets.setSecret("k", for: instance.id.uuidString)
        return StaticConnectionProvider(secrets: secrets)
    }
    var range: DateInterval {
        DateInterval(start: try! Date("2026-12-01T00:00:00Z", strategy: .iso8601), duration: 30 * 86_400)
    }

    func load(_ name: String) throws -> Data { try fixture(name, in: .module) }

    @Test func calendarEvents() async throws {
        StubURLProtocol.route(host: host, ["GET /api/v1/calendar": .json(try load("calendar"))])
        let events = try await LidarrCalendarSource(instance: instance, http: http, connections: connections).events(in: range)
        #expect(events.count == 2)
        let fossora = try #require(events.first)
        #expect(fossora.id == "lidarr-00000000-0000-0000-0000-000000000001-alb-9")
        #expect(fossora.title == "Björk")
        #expect(fossora.subtitle == "Fossora")
        #expect(fossora.detail == "Album")
        #expect(fossora.mediaID == 9)
        #expect(fossora.kindID == "lidarr")
        #expect(fossora.hasFile == false)
        #expect(fossora.poster?.url.absoluteString == "https://\(host)/api/v1/mediacover/album/9/cover-500.jpg")
        let single = events[1]
        #expect(single.hasFile == true)
        // No album cover: the artist's poster.
        #expect(single.poster?.url.absoluteString == "https://\(host)/api/v1/mediacover/artist/1/poster-500.jpg")
    }

    @Test func queueItems() async throws {
        StubURLProtocol.route(host: host, ["GET /api/v1/queue": .json(try load("queue"))])
        let items = try await LidarrActivitySource(instance: instance, http: http, connections: connections).items()
        #expect(items.count == 2)
        #expect(items[0].id == "lidarr-00000000-0000-0000-0000-000000000001-q-77")
        #expect(items[0].title == "Björk")
        #expect(items[0].subtitle == "Fossora")
        #expect(items[0].progress == 0.75)
        #expect(items[0].downloadID == "ABC")
        #expect(items[1].title == "Unknown.Release.2024")
        #expect(items[1].subtitle == nil)
        #expect(items[1].needsImportAction)
    }

    @Test func removeSendsV1Delete() async throws {
        StubURLProtocol.route(host: host, ["DELETE /api/v1/queue/77": .json(Data())])
        try await LidarrActivitySource(instance: instance, http: http, connections: connections)
            .remove(itemID: "lidarr-00000000-0000-0000-0000-000000000001-q-77", blocklist: false)
        #expect(StubURLProtocol.requests(for: host).last?.httpMethod == "DELETE")
    }

    @Test func removeRejectsForeignID() async {
        await #expect(throws: APIError.notFound) {
            try await LidarrActivitySource(instance: instance, http: http, connections: connections).remove(itemID: "sonarr-x-q-1", blocklist: false)
        }
    }
}

@Suite struct LidarrHistoryTests {
    let host = uniqueHost()
    let secrets = InMemorySecretStore()
    var instance: ServiceInstance {
        ServiceInstance(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, kindID: "lidarr", name: "Lidarr",
                        baseURL: URL(string: "https://\(host)/")!)
    }
    var source: LidarrHistorySource {
        try! secrets.setSecret("k", for: instance.id.uuidString)
        return LidarrHistorySource(instance: instance, http: HTTPClient(session: StubURLProtocol.session()), connections: StaticConnectionProvider(secrets: secrets))
    }

    @Test func historyItems() async throws {
        StubURLProtocol.route(host: host, ["GET /api/v1/history": .json(try fixture("history", in: .module))])
        let page = try await source.history(page: 1, pageSize: 50, filter: .all)
        #expect(page.totalRecords == 2)
        let imported = try #require(page.items.first)
        #expect(imported.event == .imported)
        #expect(imported.mediaTitle == "Björk")
        #expect(imported.episode == "Homogenic · Hunter")
        #expect(imported.mediaID == 3)
        #expect(imported.quality == "FLAC")
        let grab = page.items[1]
        #expect(grab.event == .grabbed)
        #expect(grab.episode == "Homogenic")
    }

    @Test func missingArtistAndAlbum() throws {
        let data = Data(#"[{"id": 1, "sourceTitle": "x", "date": "2026-12-10T08:00:00Z", "eventType": "trackFileRetagged", "albumId": 0}]"#.utf8)
        let records = try JSONDecoder.server.decode([LidarrHistoryRecord].self, from: data)
        let item = try #require(LidarrHistory.items(records, instance: instance).first)
        #expect(item.mediaTitle == "Unknown Artist")
        #expect(item.episode == nil)
        #expect(item.mediaID == nil)
        #expect(item.event == .retagged)
    }

    @Test func albumScreenShowsTrackOnly() throws {
        let records = try JSONDecoder.server.decode(PagedRecords<LidarrHistoryRecord>.self, from: fixture("history", in: .module)).records
        #expect(LidarrHistory.albumItems(records, instance: instance).map(\.episode) == ["Hunter", nil])
    }

    @Test func historyFilterNumbers() {
        #expect(LidarrHistory.eventTypes(.all) == [])
        #expect(LidarrHistory.eventTypes(.grabbed) == [1])
        #expect(LidarrHistory.eventTypes(.imported) == [3])
        #expect(LidarrHistory.eventTypes(.failed) == [4])
        #expect(LidarrHistory.eventTypes(.deleted) == [5])
        #expect(LidarrHistory.eventTypes(.renamed) == [6])
        #expect(LidarrHistory.eventTypes(.ignored) == [10])
    }

    @Test func markFailedOnlyForGrabs() async throws {
        StubURLProtocol.route(host: host, ["GET /api/v1/history": .json(try fixture("history", in: .module))])
        let items = try await source.history(page: 1, pageSize: 50, filter: .all).items
        await #expect(throws: APIError.notFound) { try await source.markFailed(items[0]) }
    }
}

/// Which picture each Lidarr screen asks for, and what it falls back to.
@Suite struct LidarrCoversTests {
    let connection = Connection(baseURL: URL(string: "https://h/")!, apiKey: "k")

    @Test func artistPosterUsesSmallCopyWithFallbacks() throws {
        let artist = Artist(id: 3, artistName: "A", images: [
            MediaImage(coverType: .poster, url: "/MediaCover/3/poster.jpg", remoteUrl: URL(string: "https://r/a.jpg")),
        ])
        let source = try #require(LidarrCovers.artistPoster(artist, connection: connection))
        #expect(source.url.absoluteString == "https://h/api/v1/mediacover/artist/3/poster-500.jpg")
        #expect(source.fallbacks.map(\.url.absoluteString) == ["https://r/a.jpg"])
    }

    @Test func albumCoverUsesSmallCopy() throws {
        let album = Album(id: 7, title: "B", artistId: 3, images: [
            MediaImage(coverType: .cover, url: "/MediaCover/Albums/7/cover.jpg", remoteUrl: nil),
        ])
        let source = try #require(LidarrCovers.albumCover(album, connection: connection))
        #expect(source.url.absoluteString == "https://h/api/v1/mediacover/album/7/cover-500.jpg")
    }

    @Test func backdropKeepsFullSizeAndFallsBackToRemote() throws {
        let artist = Artist(id: 3, artistName: "A", images: [
            MediaImage(coverType: .fanart, url: "/MediaCover/3/fanart.jpg", remoteUrl: URL(string: "https://r/f.jpg")),
        ])
        let source = try #require(LidarrCovers.artistBackdrop(artist, connection: connection))
        #expect(source.url.absoluteString == "https://h/api/v1/mediacover/artist/3/fanart.jpg")
        #expect(source.fallbacks.map(\.url.absoluteString) == ["https://r/f.jpg"])
    }

    static let artistMBID = "f0d1a1a6-0f0b-4a2b-9f5c-1c2d3e4f5a6b"
    static let groupMBID = "0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d"

    /// Deezer comes only after every copy Lidarr offers.
    @Test func artistPosterTriesDeezerLast() throws {
        let artist = Artist(id: 3, artistName: "A", images: [
            MediaImage(coverType: .poster, url: "/MediaCover/3/poster.jpg", remoteUrl: URL(string: "https://r/a.jpg")),
        ], foreignArtistId: Self.artistMBID)
        let source = try #require(LidarrCovers.artistPoster(artist, connection: connection))
        #expect(source.url.absoluteString == "https://h/api/v1/mediacover/artist/3/poster-500.jpg")
        #expect(source.fallbacks.map(\.url.absoluteString) == ["https://r/a.jpg", "foyer-art://deezer/artist/\(Self.artistMBID)"])
    }

    @Test func artistWithoutPosterAsksDeezer() throws {
        let artist = Artist(id: 3, artistName: "A", images: [], foreignArtistId: Self.artistMBID)
        let source = try #require(LidarrCovers.artistPoster(artist, connection: connection))
        #expect(source.url.absoluteString == "foyer-art://deezer/artist/\(Self.artistMBID)")
        #expect(source.fallbacks.isEmpty)
        #expect(LidarrCovers.artistPoster(Artist(id: 4, artistName: "B", images: []), connection: connection) == nil)
    }

    @Test func albumWithoutCoverAsksDeezerThenArtist() throws {
        let artist = Artist(id: 3, artistName: "A", images: [
            MediaImage(coverType: .poster, url: "/MediaCover/3/poster.jpg", remoteUrl: nil),
        ], foreignArtistId: Self.artistMBID)
        let album = Album(id: 7, title: "B", artistId: 3, foreignAlbumId: Self.groupMBID, images: [])
        let source = try #require(LidarrCovers.albumCover(album, artist: artist, connection: connection))
        #expect(source.url.absoluteString == "foyer-art://deezer/album/\(Self.groupMBID)")
        #expect(source.fallbacks.map(\.url.absoluteString) == [
            "https://h/api/v1/mediacover/artist/3/poster-500.jpg",
            "foyer-art://deezer/artist/\(Self.artistMBID)",
        ])
    }

    static var newest: AlbumArt {
        AlbumArt(foreignAlbumId: groupMBID, images: [
            MediaImage(coverType: .cover, url: "https://coverartarchive.org/release/x/1.jpg", remoteUrl: URL(string: "https://coverartarchive.org/release/x/1.jpg")),
        ])
    }

    @Test func backdropFallbackIsDeezerThenNewestCover() {
        let artist = Artist(id: 3, artistName: "A", images: [], foreignArtistId: Self.artistMBID, lastAlbum: Self.newest)
        #expect(LidarrCovers.artistBackdrop(artist, connection: connection) == nil)
        let source = LidarrCovers.artistBackdropFallback(artist, connection: connection)
        #expect(source?.url.absoluteString == "foyer-art://deezer/artist/\(Self.artistMBID)")
        #expect(source?.fallbacks.map(\.url.absoluteString) == [
            "https://coverartarchive.org/release/x/1.jpg",
            "foyer-art://deezer/album/\(Self.groupMBID)",
        ])
        #expect(LidarrCovers.artistBackdropFallback(Artist(id: 4, artistName: "B", images: []), connection: connection) == nil)
    }

    /// No poster from Lidarr or Deezer: the newest album's cover, no server key sent to its public host.
    @Test func artistPosterEndsWithNewestAlbumCover() throws {
        let artist = Artist(id: 3, artistName: "A", images: [], foreignArtistId: Self.artistMBID, lastAlbum: Self.newest)
        let source = try #require(LidarrCovers.artistPoster(artist, connection: connection))
        #expect(source.url.absoluteString == "foyer-art://deezer/artist/\(Self.artistMBID)")
        #expect(source.fallbacks.first?.url.absoluteString == "https://coverartarchive.org/release/x/1.jpg")
        #expect(source.fallbacks.first?.headers.isEmpty == true)
        #expect(source.fallbacks.last?.url.absoluteString == "foyer-art://deezer/album/\(Self.groupMBID)")
    }

    @Test func decodesLastAlbumArt() throws {
        let json = #"{"id":1,"artistName":"A","lastAlbum":{"id":9,"title":"T","foreignAlbumId":"g","images":[{"coverType":"cover","url":"https://c/1.jpg","remoteUrl":"https://c/1.jpg"}]}}"#
        let artist = try JSONDecoder().decode(Artist.self, from: Data(json.utf8))
        #expect(artist.lastAlbum?.foreignAlbumId == "g")
        #expect(artist.lastAlbum?.images.first?.coverType == .cover)
    }

    @Test func albumCoverChainKeepsLidarrFirst() throws {
        let album = Album(id: 7, title: "B", artistId: 3, foreignAlbumId: Self.groupMBID, images: [
            MediaImage(coverType: .cover, url: "/MediaCover/Albums/7/cover.jpg", remoteUrl: URL(string: "https://r/c.jpg")),
        ])
        let source = try #require(LidarrCovers.albumCover(album, connection: connection))
        #expect(source.url.absoluteString == "https://h/api/v1/mediacover/album/7/cover-500.jpg")
        #expect(source.fallbacks.map(\.url.absoluteString) == ["https://r/c.jpg", "foyer-art://deezer/album/\(Self.groupMBID)"])
    }

    /// Search results come from the public image host directly; the server's proxy copy
    /// (it downloads the same file first) is only the fallback.
    @Test func lookupPosterPrefersRemote() throws {
        let raw = try JSONDecoder().decode(JSONValue.self, from: Data(#"""
        {"artistName":"A","foreignArtistId":"f","images":[{"coverType":"poster","url":"/MediaCoverProxy/abc/a.jpg","remoteUrl":"https://r/a.jpg"}]}
        """#.utf8))
        let lookup = try ArtistLookup(raw: raw)
        let source = try #require(LidarrCovers.lookupPoster(lookup, connection: connection))
        #expect(source.url.absoluteString == "https://r/a.jpg")
        #expect(source.headers.isEmpty)
        #expect(source.fallbacks.map(\.url.absoluteString) == ["https://h/MediaCoverProxy/abc/a.jpg"])
    }
}
