import Core
import SeerrCore
import SharedUI
import SwiftUI

/// Trending and search on one Seerr server, opened straight from Home's top bar.
struct DiscoverScreen: View {
    let instances: [ServiceInstance]

    @Environment(AppEnvironment.self) private var environment
    @AppStorage("seerr.discover.server") private var savedServer = ""
    @State private var model: SeerrDiscoverModel?
    @State private var loadedFor: LoadID?

    private struct LoadID: Hashable {
        let servers: [InstanceLoadKey]
        let chosen: String
    }

    private var servers: [SeerrServer] { environment.seerrServers(instances) }
    private var chosen: SeerrServer? {
        servers.first { $0.tag.id.uuidString == savedServer } ?? servers.first
    }

    var body: some View {
        Group {
            if let model {
                DiscoverContent(model: model)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle("Discover")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if servers.count > 1 {
                ToolbarItem(placement: .topBarLeading) {
                    Menu(chosen?.tag.name ?? "Server", systemImage: "server.rack") {
                        Picker("Server", selection: Binding(get: { chosen?.tag.id.uuidString ?? "" }, set: { savedServer = $0 })) {
                            ForEach(servers, id: \.tag.id) { Text($0.tag.name).tag($0.tag.id.uuidString) }
                        }
                    }
                }
            }
        }
        .task(id: LoadID(servers: environment.seerrKey(instances), chosen: chosen?.tag.id.uuidString ?? "")) {
            let id = LoadID(servers: environment.seerrKey(instances), chosen: chosen?.tag.id.uuidString ?? "")
            guard loadedFor != id, let server = chosen else { return }
            let fresh = SeerrDiscoverModel(server: server)
            model = fresh
            loadedFor = id
            await fresh.loadTrending()
        }
    }
}

private struct DiscoverContent: View {
    @Bindable var model: SeerrDiscoverModel
    @Environment(\.homePush) private var push

    private var typeBinding: Binding<SeerrMediaType?> {
        // Trending reloads for the new type even while a search shows, so clearing the
        // search shows the right list.
        Binding(get: { model.type }, set: { new in Task { await model.setType(new) } })
    }

    var body: some View {
        ScrollView {
            // Lazy, so the bottom spinner only appears (and asks for the next page) once
            // scrolled to; in a plain VStack it counts as shown straight away.
            LazyVStack(alignment: .leading, spacing: 16) {
                Picker("Show", selection: typeBinding) {
                    Text("All").tag(SeerrMediaType?.none)
                    Text("Movies").tag(SeerrMediaType?.some(.movie))
                    Text("Series").tag(SeerrMediaType?.some(.tv))
                }
                .pickerStyle(.segmented)
                if let results = model.results {
                    section(title: nil, state: results, titles: model.shownResults ?? [], more: model.canLoadMoreResults) {
                        await model.loadMoreResults()
                    }
                } else {
                    section(title: "Trending", state: model.trending, titles: model.trending.value ?? [], more: model.canLoadMoreTrending) {
                        await model.loadMoreTrending()
                    }
                }
            }
            .padding(.horizontal)
        }
        .searchable(text: $model.query, prompt: "Movies and Shows")
        .task(id: model.query) { await model.search() }
        .refreshable { await model.loadTrending() }
    }

    @ViewBuilder private func section(
        title: String?, state: Loadable<[SeerrTitle]>, titles: [SeerrTitle], more: Bool, loadMore: @escaping () async -> Void
    ) -> some View {
        if let title { Text(title).font(.headline) }
        switch state {
        case .idle, .loading(previous: nil):
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 24)
        case let .failed(error, previous: nil):
            ContentUnavailableView {
                Label("Couldn't Load", systemImage: "exclamationmark.triangle")
            } description: {
                Text(error.userMessage)
            } actions: {
                Button("Try Again") {
                    Task {
                        if title == nil { await model.search() } else { await model.loadTrending() }
                    }
                }
                    .buttonStyle(.borderedProminent)
            }
        default:
            if titles.isEmpty {
                if title == nil {
                    ContentUnavailableView.search(text: model.query)
                } else {
                    ContentUnavailableView("Nothing Trending", systemImage: "sparkle.magnifyingglass")
                }
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 105), spacing: 12)], spacing: 16) {
                    ForEach(titles) { item in
                        Button {
                            push(HomeRoute(card: SeerrModule.cardID, screen: SeerrModule.titleScreen(server: model.server.tag.id, id: item.id)))
                        } label: {
                            DiscoverTile(title: item, base: model.server.baseURL)
                        }
                        .buttonStyle(.plain)
                    }
                }
                if more {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        // Keyed by pages loaded: the spinner stays on screen between pages, and
                        // a plain .task would only ever ask for the second page.
                        .task(id: model.pageLoads) { await loadMore() }
                }
            }
        }
    }
}

/// A poster with Seerr's status badge, the title and the year.
struct DiscoverTile: View {
    let title: SeerrTitle
    let base: URL

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            PosterView(source: SeerrImages.poster(title.posterPath, base: base))
                .clipShape(.rect(cornerRadius: 6, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    let status = SeerrTitleStatus(title.mediaInfo)
                    if let label = status.label {
                        Image(systemName: status == .available || status == .partlyAvailable ? "checkmark.circle.fill" : "clock.fill")
                            .font(.footnote)
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, status.color)
                            .padding(4)
                            .accessibilityLabel(label)
                    }
                }
            Text(title.name).font(.footnote).lineLimit(1)
            Text(title.year.map(String.init) ?? (title.id.type == .tv ? "Series" : "Movie"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
