import Core
import SeerrCore
import SharedUI
import SwiftUI

/// Finds the Seerr server for a pushed title and shows it.
struct TitleLoader: View {
    let instances: [ServiceInstance]
    let server: UUID
    let id: SeerrTitleID

    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        if let found = environment.seerrServers(instances).first(where: { $0.tag.id == server }) {
            TitleScreen(server: found, id: id)
        } else {
            ContentUnavailableView("Server Not Found", systemImage: "server.rack", description: Text("This Seerr server was removed or switched off."))
        }
    }
}

/// A movie or show: backdrop, poster, facts, its status, its seasons, and Request.
struct TitleScreen: View {
    @State private var model: SeerrTitleModel
    @State private var requesting: Bool?
    @State private var arrLink: ArrLink?
    /// Found once the title loads; the More menu offers it.
    @State private var pendingArrLink: ArrLink?

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.openURL) private var openURL

    init(server: SeerrServer, id: SeerrTitleID) {
        _model = State(initialValue: SeerrTitleModel(server: server, id: id))
    }

    @State private var showFullOverview = false

    var body: some View {
        LoadableView(model.title, isEmpty: { _ in false }, emptyTitle: "", retry: { await model.load() }) { title in
            List {
                Section {
                    header(title)
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                if title.id.type == .tv {
                    seasons(title)
                }
                detailsSection(title)
                if !title.details.cast.isEmpty {
                    castSection(title.details.cast)
                }
                if let requests = title.mediaInfo?.requests, !requests.isEmpty {
                    requestsSection(requests, in: title)
                }
            }
            .listStyle(.insetGrouped)
        }
        .refreshable { await model.load() }
        .navigationTitle(model.title.value?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // As on the movie and series screens, the header shows the name, so the bar shows none.
            // The title stays set for the back button's history menu.
            ToolbarItem(placement: .principal) { Color.clear.frame(width: 0, height: 0).accessibilityHidden(true) }
            ToolbarItem(placement: .primaryAction) { moreMenu }
        }
        .sheet(item: Binding(get: { requesting.map(RequestQuality.init) }, set: { requesting = $0?.is4k })) { quality in
            RequestSheet(model: model, draft: model.makeDraft(is4k: quality.is4k))
        }
        .navigationDestination(item: $arrLink) { link in
            link.view
        }
        .task {
            if model.title.value == nil { await model.load() }
            await findArrLink()
        }
    }

    /// The movie detail screen's header: backdrop with the poster, name and facts over it, the
    /// status, then Request on the page, then the overview.
    private func header(_ title: SeerrTitle) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack(alignment: .bottomLeading) {
                BackdropView(source: SeerrImages.backdrop(title.backdropPath, base: model.server.baseURL), height: 220)
                    .overlay(LinearGradient(colors: [.black.opacity(0.2), .black.opacity(0.35), .black.opacity(0.85)], startPoint: .top, endPoint: .bottom))
                HStack(alignment: .bottom, spacing: 12) {
                    PosterView(source: SeerrImages.poster(title.posterPath, base: model.server.baseURL), width: 96)
                        .clipShape(.rect(cornerRadius: 6, style: .continuous))
                        .shadow(radius: 6)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title.name).font(.title2.bold()).lineLimit(2)
                        Text(facts(title)).font(.subheadline).lineLimit(2)
                        statusCapsule(SeerrTitleStatus(title.mediaInfo))
                    }
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.6), radius: 3, y: 1)
                }
                .padding(16)
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            requestButtons(title)

            let scores = scoreList(title)
            if !scores.isEmpty {
                scoreRow(scores)
            }

            about(title)
        }
        .padding(.vertical, 8)
    }

    /// The tagline, then the overview: four lines, tap to expand.
    @ViewBuilder private func about(_ title: SeerrTitle) -> some View {
        if let tagline = title.details.tagline {
            Text(tagline)
                .font(.subheadline.italic())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
        }

        if let overview = title.overview, !overview.isEmpty {
            Text(overview)
                .font(.callout)
                .lineLimit(showFullOverview ? nil : 4)
                .onTapGesture { withAnimation { showFullOverview.toggle() } }
                .padding(.horizontal, 4)
        }
    }

    @ViewBuilder private func statusCapsule(_ status: SeerrTitleStatus) -> some View {
        if let label = status.label {
            Text(label)
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background(status.color.opacity(0.85), in: .capsule)
                .padding(.top, 2)
        }
    }

    /// Request (and Request in 4K when Seerr has a 4K server), full width on the page. A title
    /// with nothing left to ask for shows why instead.
    @ViewBuilder private func requestButtons(_ title: SeerrTitle) -> some View {
        let standard = model.canRequest()
        let fourK = model.has4KServer && model.canRequest(is4k: true)
        if standard || fourK {
            // Side by side at equal width, or stacked when they don't fit (paired-button rule).
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { requestButtonPair(standard: standard, fourK: fourK) }
                VStack(spacing: 12) { requestButtonPair(standard: standard, fourK: fourK) }
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .disabled(model.sending)
        } else if let note = model.allSeasonsRequestedNote, SeerrTitleStatus(title.mediaInfo) != .available {
            Text(note).font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 4)
        }
    }

    @ViewBuilder private func requestButtonPair(standard: Bool, fourK: Bool) -> some View {
        if standard {
            Button { requesting = false } label: { requestLabel("Request", systemImage: "plus") }
        }
        if fourK {
            Button { requesting = true } label: { requestLabel("Request in 4K", systemImage: "4k.tv") }
        }
    }

    /// The icon and word centred together across the whole button. A plain `Label` here kept
    /// room for its icon on the left and pushed the word off centre.
    private func requestLabel(_ text: String, systemImage: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
            Text(text).lineLimit(1)
        }
        .font(.body.weight(.semibold))
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private struct Score: Identifiable {
        let label: String
        let value: String
        var id: String { label }
    }

    private func scoreList(_ title: SeerrTitle) -> [Score] {
        var list: [Score] = []
        if let vote = title.details.voteAverage { list.append(Score(label: "TMDB", value: vote.formatted(.number.precision(.fractionLength(1))))) }
        if let ratings = model.ratings {
            if let critics = ratings.criticsScore { list.append(Score(label: "Critics", value: "\(critics)%")) }
            if let audience = ratings.audienceScore { list.append(Score(label: "Audience", value: "\(audience)%")) }
            if let imdb = ratings.imdbScore { list.append(Score(label: "IMDb", value: imdb.formatted(.number.precision(.fractionLength(1))))) }
        }
        return list
    }

    /// Scores in a row like Home's Today card: the number over a small label. Critics and
    /// Audience are Rotten Tomatoes'.
    private func scoreRow(_ scores: [Score]) -> some View {
        HStack(alignment: .top) {
            ForEach(scores) { score in
                VStack(spacing: 2) {
                    Text(score.value).font(.title3.bold()).monospacedDigit()
                    Text(score.label).font(.footnote).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.vertical, 12)
        .foyerCard()
    }

    private static let dayStyle: Date.FormatStyle = {
        var style = Date.FormatStyle.dateTime.day().month().year()
        style.timeZone = TimeZone(identifier: "UTC")!
        return style
    }()

    private func day(_ text: String?) -> String? {
        SeerrTitleDetails.day(text).map { $0.formatted(Self.dayStyle) }
    }

    /// Everything else Seerr knows, as the movie screen's Releases rows.
    @ViewBuilder private func detailsSection(_ title: SeerrTitle) -> some View {
        let details = title.details
        let isTV = title.id.type == .tv
        Section("Details") {
            if let status = details.status { LabeledContent("Status", value: status) }
            if let date = day(details.releaseDate) { LabeledContent(isTV ? "First Aired" : "Released", value: date) }
            if isTV, let date = day(details.lastAirDate) { LabeledContent("Last Aired", value: date) }
            if let next = details.nextEpisode, let date = day(next.airDate) {
                let code = [next.seasonNumber.map { "S\($0)" }, next.episodeNumber.map { "E\($0)" }].compactMap { $0 }.joined()
                LabeledContent("Next Episode", value: code.isEmpty ? date : "\(code) · \(date)")
            }
            if let episodes = details.numberOfEpisodes, episodes > 0 { LabeledContent("Episodes", value: String(episodes)) }
            if !details.makers.isEmpty { LabeledContent(isTV ? "Created By" : "Directed By", value: details.makers.joined(separator: ", ")) }
            if !details.companies.isEmpty {
                LabeledContent(isTV ? "Network" : (details.companies.count == 1 ? "Studio" : "Studios"), value: details.companies.joined(separator: ", "))
            }
            if !title.genres.isEmpty { LabeledContent("Genres", value: title.genres.joined(separator: ", ")) }
            if let code = details.originalLanguage {
                LabeledContent("Language", value: Locale.current.localizedString(forLanguageCode: code) ?? code.uppercased())
            }
            if let budget = details.budget { LabeledContent("Budget", value: money(budget)) }
            if let revenue = details.revenue { LabeledContent("Box Office", value: money(revenue)) }
            if let trailer = details.trailer {
                Button("Watch Trailer", systemImage: "play.rectangle") { openURL(trailer) }
            }
        }
    }

    private func money(_ dollars: Int) -> String {
        dollars.formatted(.currency(code: "USD").precision(.fractionLength(0)))
    }

    /// The top-billed cast, scrolling sideways: round photo, name, character.
    private func castSection(_ cast: [SeerrCastMember]) -> some View {
        Section("Cast") {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(cast) { person in
                        VStack(spacing: 4) {
                            PosterView(source: SeerrImages.profile(person.profilePath, base: model.server.baseURL), width: 64, aspectRatio: 1)
                                .clipShape(.circle)
                            Text(person.name).font(.footnote.weight(.medium)).lineLimit(2)
                            if let character = person.character, !character.isEmpty {
                                Text(character).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }
                        .multilineTextAlignment(.center)
                        .frame(width: 80)
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 8)
            }
            .listRowInsets(EdgeInsets())
        }
    }

    /// Who asked for this title, when, and where each request stands.
    private func requestsSection(_ requests: [SeerrRequest], in title: SeerrTitle) -> some View {
        Section("Requests") {
            ForEach(requests) { request in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 8) {
                            Text(request.requestedBy?.displayName ?? "Someone")
                            if request.is4k { FourKChip() }
                        }
                        Text(requestLine(request)).font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer()
                    let status = requestStatus(request, in: title)
                    Text(status.label).font(.footnote).foregroundStyle(seerrColor(status.color))
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func requestLine(_ request: SeerrRequest) -> String {
        var parts: [String] = []
        if !request.seasons.isEmpty {
            parts.append(request.seasons.count == 1 ? "Season \(request.seasons[0])" : "Seasons " + request.seasons.map(String.init).joined(separator: ", "))
        }
        if let when = request.createdAt { parts.append(when.formatted(.relative(presentation: .named, unitsStyle: .abbreviated))) }
        if let by = request.modifiedBy?.displayName, request.status == .approved || request.status == .declined {
            parts.append("\(request.status == .approved ? "Approved" : "Declined") by \(by)")
        }
        return parts.isEmpty ? (request.type == .tv ? "Series" : "Movie") : parts.joined(separator: " · ")
    }

    /// An approved request inside a title carries no media of its own, so its state comes from the title.
    private func requestStatus(_ request: SeerrRequest, in title: SeerrTitle) -> (label: String, color: String) {
        let status = SeerrTitleStatus(title.mediaInfo, is4k: request.is4k)
        if request.status == .approved, status != .requested, let label = status.label {
            return (label, status.colorName)
        }
        return (SeerrRequestBadge.label(request), SeerrRequestBadge.colorName(request))
    }

    private func facts(_ title: SeerrTitle) -> String {
        var parts: [String] = []
        if let year = title.year { parts.append(String(year)) }
        if let runtime = title.runtime, runtime > 0 { parts.append("\(runtime) min") }
        let seasons = title.seasons.filter { $0.seasonNumber > 0 }.count
        if title.id.type == .tv, seasons > 0 { parts.append(seasons == 1 ? "1 Season" : "\(seasons) Seasons") }
        parts += title.genres.prefix(2)
        return parts.joined(separator: " · ")
    }

    private func seasons(_ title: SeerrTitle) -> some View {
        let requestable = Set(model.requestable())
        return Section("Seasons") {
            ForEach(title.seasons.filter { $0.seasonNumber > 0 }, id: \.seasonNumber) { season in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(season.name ?? "Season \(season.seasonNumber)")
                        if let count = season.episodeCount {
                            Text(count == 1 ? "1 episode" : "\(count) episodes").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    seasonStatus(season.seasonNumber, in: title, requestable: requestable)
                }
            }
        }
    }

    @ViewBuilder private func seasonStatus(_ number: Int, in title: SeerrTitle, requestable: Set<Int>) -> some View {
        let state = title.mediaInfo?.seasons.first { $0.seasonNumber == number }?.status
        switch state {
        case .available?: Text("Available").font(.footnote).foregroundStyle(.green)
        case .partiallyAvailable?: Text("Partly Available").font(.footnote).foregroundStyle(.green)
        case .processing?: Text("Processing").font(.footnote).foregroundStyle(.purple)
        case .pending?: Text("Pending").font(.footnote).foregroundStyle(.yellow)
        default:
            if !requestable.contains(number) {
                Text("Requested").font(.footnote).foregroundStyle(.purple)
            }
        }
    }

    private var moreMenu: some View {
        MoreMenu {
            if let title = model.title.value {
                Button("Open in Web UI", systemImage: "safari") {
                    openURL(WebLink(title: "", path: "\(title.id.type == .tv ? "tv" : "movie")/\(title.id.tmdbId)", systemImage: "safari").url(base: model.server.baseURL))
                }
            }
            if let link = pendingArrLink {
                Button(link.title, systemImage: model.id.type == .tv ? "tv" : "film") { arrLink = link }
            }
        }
    }

    /// Open in Radarr or Sonarr, when the title is on an arr server Foyer also has.
    private func findArrLink() async {
        guard let title = model.title.value, let info = title.mediaInfo, let item = info.externalServiceId else { return }
        let kind = title.id.type == .tv ? "sonarr" : "radarr"
        let candidates = environment.enabledInstances().filter { $0.kindID == kind }
        guard !candidates.isEmpty, let module = environment.registry.module(for: kind) else { return }
        let client = model.server.client
        let addresses = (try? await client.arrAddresses(title.id.type)) ?? []
        let address = addresses.first { $0.id == info.serviceId && !$0.is4k }
        guard let instance = SeerrArrMatch.instance(for: address, among: candidates),
              let view = module.detailView(mediaID: item, instance: instance, context: environment.context) else { return }
        pendingArrLink = ArrLink(title: "Show in \(module.kind.displayName)", view: view)
    }
}

private struct RequestQuality: Identifiable {
    let is4k: Bool
    var id: Bool { is4k }
    init(_ is4k: Bool) { self.is4k = is4k }
}

/// Foyer's own Radarr or Sonarr screen for this title.
struct ArrLink: Identifiable, Hashable {
    let title: String
    let view: AnyView
    var id: String { title }
    static func == (a: ArrLink, b: ArrLink) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}
