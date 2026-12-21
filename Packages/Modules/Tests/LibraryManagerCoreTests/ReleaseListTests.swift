import Core
import Foundation
import Testing
@testable import LibraryManagerCore

private func rel(
    _ guid: String, indexer: String = "LST", quality: String = "WEBDL-1080p", weight: Int = 100, score: Int = 0,
    size: Int64 = 1_000_000_000, languages: [String] = ["English"], seeders: Int? = 10, proto: ReleaseProtocol = .torrent,
    age: Double = 10, approved: Bool = true, episodes: Int = 1, fullSeason: Bool = false
) -> Release {
    Release(
        guid: guid, indexerId: 1, indexer: indexer, title: guid, qualityName: quality, qualityWeight: weight,
        customFormatScore: score, size: size, languages: languages, seeders: seeders, protocol: proto,
        ageHours: age, approved: approved, rejected: !approved, rejections: approved ? [] : ["No"],
        fullSeason: fullSeason, episodeCount: episodes
    )
}

@Suite struct ReleaseListTests {
    @Test func defaultOrderApprovedThenScoreThenWeight() {
        let list = ReleaseList(releases: [
            rel("rejected-high", score: 5000, approved: false),
            rel("approved-low-weight", weight: 10, score: 100),
            rel("approved-high-weight", weight: 500, score: 100),
            rel("approved-top", score: 200),
        ], runtimeMinutes: nil)
        let order = list.visible(filter: .none, sortField: .standard, descending: true).map(\.guid)
        #expect(order == ["approved-top", "approved-high-weight", "approved-low-weight", "rejected-high"])
    }

    @Test func sortBySizeDescendingAndAscending() {
        let list = ReleaseList(releases: [rel("m", size: 2), rel("l", size: 3), rel("s", size: 1)], runtimeMinutes: nil)
        #expect(list.visible(filter: .none, sortField: .size, descending: true).map(\.guid) == ["l", "m", "s"])
        #expect(list.visible(filter: .none, sortField: .size, descending: false).map(\.guid) == ["s", "m", "l"])
        #expect(ReleaseSortField.size.defaultDescending)
    }

    @Test func ageSortNewestFirstByDefault() {
        #expect(!ReleaseSortField.age.defaultDescending)
        let list = ReleaseList(releases: [rel("old", age: 500), rel("new", age: 1)], runtimeMinutes: nil)
        let field = ReleaseSortField.age
        #expect(list.visible(filter: .none, sortField: field, descending: field.defaultDescending).map(\.guid) == ["new", "old"])
    }

    @Test func filterByIndexerAndQualityCombine() {
        let list = ReleaseList(releases: [
            rel("a", indexer: "LST", quality: "WEBDL-1080p"),
            rel("b", indexer: "NZBgeek", quality: "WEBDL-1080p"),
            rel("c", indexer: "LST", quality: "Bluray-720p"),
            rel("d", indexer: "Other", quality: "WEBDL-1080p"),
        ], runtimeMinutes: nil)
        var filter = ReleaseFilter.none
        filter.indexers = ["LST", "NZBgeek"]
        filter.qualities = ["WEBDL-1080p"]
        #expect(Set(list.visible(filter: filter, sortField: .standard, descending: true).map(\.guid)) == ["a", "b"])
    }

    @Test func minimumSeedersIgnoresUsenet() {
        let list = ReleaseList(releases: [rel("t", seeders: 2), rel("u", seeders: nil, proto: .usenet)], runtimeMinutes: nil)
        var filter = ReleaseFilter.none
        filter.minimumSeeders = 10
        #expect(list.visible(filter: filter, sortField: .standard, descending: true).map(\.guid) == ["u"])
    }

    @Test func hideRejected() {
        let list = ReleaseList(releases: [rel("ok"), rel("no", approved: false)], runtimeMinutes: nil)
        var filter = ReleaseFilter.none
        filter.hideRejected = true
        #expect(list.visible(filter: filter, sortField: .standard, descending: true).map(\.guid) == ["ok"])
        #expect(list.totalCount == 2)
        #expect(list.rejectedCount == 1)
    }

    @Test func optionsCarryCounts() {
        let list = ReleaseList(releases: [rel("a", indexer: "NZBgeek"), rel("b", indexer: "LST"), rel("c", indexer: "LST")], runtimeMinutes: nil)
        #expect(list.indexerOptions == [FilterOption(value: "LST", count: 2), FilterOption(value: "NZBgeek", count: 1)])
        #expect(list.qualityOptions == [FilterOption(value: "WEBDL-1080p", count: 3)])
        #expect(list.languageOptions == [FilterOption(value: "English", count: 3)])
    }

    @Test func bitrateForMovie() throws {
        let release = rel("m", size: 5_800_000_000)
        let mbps = try #require(ReleaseList(releases: [release], runtimeMinutes: 90).bitrateMbps(release))
        #expect(abs(mbps - 8.59) < 0.01)
    }

    @Test func seasonPackBitrateUsesEpisodeCount() throws {
        let pack = rel("pack", size: 40_000_000_000, episodes: 10, fullSeason: true)
        let mbps = try #require(ReleaseList(releases: [pack], runtimeMinutes: 60).bitrateMbps(pack))
        #expect(abs(mbps - 8.89) < 0.01)
    }

    @Test func bitrateNilWithoutRuntime() {
        let release = rel("m")
        #expect(ReleaseList(releases: [release], runtimeMinutes: nil).bitrateMbps(release) == nil)
        #expect(ReleaseList(releases: [release], runtimeMinutes: 0).bitrateMbps(release) == nil)
    }

    @Test func filteredEmptyIsDistinguishable() {
        #expect(ReleaseList.emptyReason(filtered: [], all: [rel("a")]) == .noMatches)
        #expect(ReleaseList.emptyReason(filtered: [], all: []) == .noResults)
        #expect(ReleaseList.emptyReason(filtered: [rel("a")], all: [rel("a")]) == nil)
    }

    @Test func activeCountCountsEachFilterOnce() {
        var filter = ReleaseFilter.none
        #expect(filter.activeCount == 0)
        filter.indexers = ["A", "B"]
        filter.hideRejected = true
        #expect(filter.activeCount == 2)
    }
}
