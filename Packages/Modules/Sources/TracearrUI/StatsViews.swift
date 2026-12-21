import Charts
import Core
import SharedUI
import SwiftUI
import TracearrCore

/// The Stats tab: how plays were delivered, when people watch, on what, the libraries, and
/// the most watched titles, over the period chosen in the toolbar. Each section loads on
/// its own and shows its own error.
struct StatsList<Header: View>: View {
    let model: StatsModel
    let instances: [ServiceInstance]
    @ViewBuilder let header: () -> Header

    /// Names the user gave libraries, by library id (Tracearr's API sends none).
    @AppStorage("tracearr.libraryNames") private var savedNames = ""
    @State private var renaming: RenameTarget?

    struct RenameTarget: Identifiable {
        let id: String
        let title: String
    }

    private var names: [String: String] {
        (try? JSONDecoder().decode([String: String].self, from: Data(savedNames.utf8))) ?? [:]
    }

    private func setName(_ name: String, for id: String) {
        var all = names
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        all[id] = trimmed.isEmpty ? nil : trimmed
        savedNames = (try? String(decoding: JSONEncoder().encode(all), as: UTF8.self)) ?? ""
    }

    var body: some View {
        List {
            header()
            if !model.loaded {
                Spinner()
            } else {
                activitySections
                librariesSection
                topSection("Most Watched Movies", model.topMovies)
                topSection("Most Watched Shows", model.topShows)
                peopleSection
            }
        }
        .listStyle(.plain)
        .sheet(item: $renaming) { target in
            RenameLibrarySheet(title: target.title, current: names[target.id] ?? "") { setName($0, for: target.id) }
        }
        .refreshable { await model.load() }
        .task { await model.load() }
    }

    @ViewBuilder private var activitySections: some View {
        switch (model.activity.value, model.activity.failure) {
        case let (nil, error?):
            Section("Playback") { SectionError(error: error, retry: model.load) }
        case let (activity?, _):
            if activity.hasPlays {
                Section("Playback") { QualityBreakdown(quality: activity.quality) }
                Section("Plays") { PlaysChart(buckets: activity.plays, period: model.period) }
                Section("By Hour") { HourChart(hours: activity.byHour) }
                Section("By Weekday") { WeekdayChart(days: activity.byWeekday) }
                if !activity.platforms.isEmpty {
                    Section("Platforms") {
                        ForEach(activity.platforms, id: \.name) { platform in
                            CountRow(title: platform.name, count: platform.count, total: activity.platforms.map(\.count).max() ?? 1)
                        }
                    }
                }
            } else {
                Section("Playback") {
                    Text("No plays in this period.").font(.subheadline).foregroundStyle(.secondary)
                }
            }
        default:
            EmptyView()
        }
    }

    @ViewBuilder private var librariesSection: some View {
        Section("Libraries") {
            switch (model.libraries.value, model.libraries.failure) {
            case let (nil, error?):
                SectionError(error: error, retry: model.load)
            case let (libraries?, _):
                if libraries.isEmpty {
                    Text("No libraries.").font(.subheadline).foregroundStyle(.secondary)
                }
                let titles = TracearrLibrary.titles(libraries, names: names)
                ForEach(Array(libraries.enumerated()), id: \.element.id) { index, library in
                    LibraryRow(title: titles[index], library: library)
                        .contextMenu {
                            Button("Rename", systemImage: "pencil") { renaming = RenameTarget(id: library.id, title: titles[index]) }
                        }
                }
            default:
                EmptyView()
            }
        }
    }

    @ViewBuilder private var peopleSection: some View {
        Section("People") {
            switch (model.people.value, model.people.failure) {
            case let (nil, error?):
                SectionError(error: error, retry: model.load)
            case let (people?, _):
                ForEach(people) { person in
                    NavigationLink {
                        PersonScreen(server: model.server, instances: instances, userID: person.id, username: person.name)
                    } label: {
                        Label(person.name, systemImage: "person.crop.circle")
                    }
                }
            default:
                EmptyView()
            }
        }
    }

    @ViewBuilder private func topSection(_ title: String, _ state: Loadable<[TracearrTopMedia]>) -> some View {
        Section(title) {
            switch (state.value, state.failure) {
            case let (nil, error?):
                SectionError(error: error, retry: model.load)
            case let (items?, _):
                if items.isEmpty {
                    Text("Nothing watched in this period.").font(.subheadline).foregroundStyle(.secondary)
                }
                ForEach(items) { item in
                    TopMediaRow(item: item, poster: model.posters[item.id])
                }
            default:
                EmptyView()
            }
        }
    }
}

/// A section that failed to load: its error and Try Again, like a paging error.
private struct SectionError: View {
    let error: APIError
    let retry: @MainActor () async -> Void

    var body: some View {
        HStack {
            Text(error.userMessage).font(.footnote).foregroundStyle(.secondary)
            Spacer()
            Button("Try Again") { Task { await retry() } }
                .buttonStyle(.borderless)
                .font(.footnote)
        }
    }
}

/// Direct play, direct stream, transcode and audio transcode as one bar, with a legend.
private struct QualityBreakdown: View {
    let quality: TracearrActivity.Quality

    private struct Tier: Identifiable {
        let name: String
        let count: Int
        let percent: Int
        let color: Color
        var id: String { name }
    }

    private var tiers: [Tier] {
        [
            Tier(name: "Direct Play", count: quality.directPlay, percent: quality.directPlayPercent, color: .green),
            Tier(name: "Direct Stream", count: quality.directStream, percent: quality.directStreamPercent, color: .blue),
            Tier(name: "Transcode", count: quality.transcode, percent: quality.transcodePercent, color: .orange),
            Tier(name: "Audio Transcode", count: quality.audioTranscode, percent: quality.audioTranscodePercent, color: .yellow),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Chart(tiers.filter { $0.count > 0 }) { tier in
                BarMark(x: .value("Plays", tier.count), stacking: .normalized)
                    .foregroundStyle(by: .value("Playback", tier.name))
            }
            .chartForegroundStyleScale(domain: tiers.map(\.name), range: tiers.map(\.color))
            .chartLegend(.hidden)
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .frame(height: 16)
            .clipShape(.capsule)
            .accessibilityHidden(true)
            ForEach(tiers) { tier in
                HStack(spacing: 8) {
                    Circle().fill(tier.color).frame(width: 8, height: 8)
                    Text(tier.name).font(.subheadline)
                    Spacer()
                    Text("\(tier.percent)%  ·  \(tier.count.formatted())")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.vertical, 4)
    }
}

/// Plays per day (per six hours for a week).
private struct PlaysChart: View {
    let buckets: [TracearrActivity.Bucket]
    let period: TracearrPeriod

    private struct Point: Identifiable {
        let date: Date
        let count: Int
        var id: Date { date }
    }

    var body: some View {
        let zone = TimeZone.current
        let points = buckets.compactMap { bucket in bucket.date(in: zone).map { Point(date: $0, count: bucket.count) } }
        Chart(points) { point in
            BarMark(x: .value("Time", point.date, unit: period == .week ? .hour : .day), y: .value("Plays", point.count))
                .foregroundStyle(.tint)
        }
        // Room at both ends, so the first and last bars stay inside the plot.
        .chartXScale(range: .plotDimension(padding: 12))
        .frame(height: 160)
        .padding(.vertical, 4)
    }
}

private struct HourChart: View {
    let hours: [TracearrActivity.Hour]

    var body: some View {
        Chart(hours, id: \.hour) { hour in
            BarMark(x: .value("Hour", hour.hour), y: .value("Plays", hour.count))
                .foregroundStyle(.tint)
        }
        .chartXScale(domain: 0...23, range: .plotDimension(padding: 8))
        .chartXAxis {
            AxisMarks(values: [0, 6, 12, 18, 23]) { value in
                AxisGridLine()
                AxisValueLabel { if let hour = value.as(Int.self) { Text(Self.label(hour)) } }
            }
        }
        .frame(height: 120)
        .padding(.vertical, 4)
    }

    /// An hour in the phone's own style ("6 PM" or "18:00").
    static func label(_ hour: Int) -> String {
        var calendar = Calendar.current
        calendar.timeZone = .current
        let date = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: .now) ?? .now
        return date.formatted(.dateTime.hour())
    }
}

private struct WeekdayChart: View {
    let days: [TracearrActivity.Weekday]

    var body: some View {
        Chart(days, id: \.day) { day in
            BarMark(x: .value("Day", day.name), y: .value("Plays", day.count))
                .foregroundStyle(.tint)
        }
        .chartXScale(range: .plotDimension(padding: 8))
        .frame(height: 120)
        .padding(.vertical, 4)
    }
}

/// A name, its count and a bar against the largest count.
private struct CountRow: View {
    let title: String
    let count: Int
    let total: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.body).lineLimit(1)
                Spacer()
                Text(count.formatted()).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }
            ProgressView(value: Double(count), total: Double(max(total, 1)))
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct LibraryRow: View {
    let title: String
    let library: TracearrLibrary

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(.body)
                Spacer()
                if library.totalBytes > 0 {
                    Text(library.totalBytes.formatted(.byteCount(style: .file)))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            Text(counts).font(.subheadline).foregroundStyle(.secondary)
            if !library.resolutions.isEmpty {
                Text(library.resolutions.map { "\(Self.resolution($0.name)) \($0.count.formatted())" }.joined(separator: " · "))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var counts: String {
        var parts: [String] = []
        if library.movies > 0 { parts.append("\(library.movies.formatted()) movies") }
        if library.shows > 0 { parts.append("\(library.shows.formatted()) shows") }
        if library.episodes > 0 { parts.append("\(library.episodes.formatted()) episodes") }
        if library.tracks > 0 { parts.append("\(library.tracks.formatted()) tracks") }
        if parts.isEmpty { parts.append("\(library.items.formatted()) items") }
        return parts.joined(separator: " · ")
    }

    /// "4k" reads 4K, "sd" SD; the rest as sent ("1080p").
    static func resolution(_ raw: String) -> String {
        switch raw.lowercased() {
        case "4k": "4K"
        case "sd": "SD"
        case "unknown": "Unknown"
        default: raw
        }
    }
}

private struct TopMediaRow: View {
    let item: TracearrTopMedia
    let poster: URL?

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            PosterView(source: poster.map { ImageSource(url: $0) }, width: 44, aspectRatio: 2.0 / 3.0)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.year.map { "\(item.title) (\(String($0)))" } ?? item.title).font(.body).lineLimit(1)
                Text(line).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var line: String {
        [
            item.plays == 1 ? "1 play" : "\(item.plays.formatted()) plays",
            TracearrFormat.duration(milliseconds: item.watchTimeMS),
            item.viewers == 1 ? "1 viewer" : "\(item.viewers.formatted()) viewers",
        ].joined(separator: " · ")
    }
}

/// A user: plays and watch time for the last week, month and all time, their top genres,
/// and their plays. Opened from the user on a stream or play.
struct PersonScreen: View {
    let server: TracearrServer
    let instances: [ServiceInstance]
    /// The Tracearr identity when known (plays carry it); live streams carry only a username.
    let userID: String?
    let username: String

    @State private var resolved: Loadable<String> = .idle

    var body: some View {
        Group {
            switch (resolved.value, resolved.failure) {
            case let (id?, _):
                PersonContent(model: PersonModel(server: server, userID: id, name: username), server: server, instances: instances)
            case let (nil, error?):
                ContentUnavailableView {
                    Label("Couldn't Load", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(error.userMessage)
                } actions: {
                    Button("Try Again") { Task { await resolve() } }
                        .buttonStyle(.borderedProminent)
                }
            default:
                ProgressView()
            }
        }
        .navigationTitle(username)
        .navigationBarTitleDisplayMode(.inline)
        .task { if case .idle = resolved { await resolve() } }
    }

    private func resolve() async {
        if let userID {
            resolved = .loaded(userID)
            return
        }
        resolved = .loading(previous: nil)
        do throws(APIError) {
            let users = try await server.client.users()
            if let user = TracearrUser.match(username, in: users) {
                resolved = .loaded(user.id)
            } else {
                resolved = .failed(.notFound, previous: nil)
            }
        } catch {
            resolved = .failed(error, previous: nil)
        }
    }
}

private struct PersonContent: View {
    @State var model: PersonModel
    let server: TracearrServer
    let instances: [ServiceInstance]

    var body: some View {
        List {
            Section {
                switch (model.stats.value, model.stats.failure) {
                case let (stats?, _):
                    window("Last 7 Days", stats.last7)
                    window("Last 30 Days", stats.last30)
                    window("All Time", stats.allTime)
                case let (nil, error?):
                    SectionError(error: error, retry: model.load)
                default:
                    Spinner()
                }
            }
            if let genres = model.stats.value?.topGenres, !genres.isEmpty {
                Section("Top Genres") {
                    ForEach(genres, id: \.name) { genre in
                        LabeledContent(genre.name, value: genre.plays == 1 ? "1 play" : "\(genre.plays.formatted()) plays")
                    }
                }
            }
            Section("Plays") {
                if model.history.items.isEmpty, case .loaded = model.history.state {
                    Text("No plays yet.").font(.subheadline).foregroundStyle(.secondary)
                }
                ForEach(model.history.items) { play in
                    let row = TracearrStreamRow(server: server.tag, baseURL: server.baseURL, stream: play.stream)
                    NavigationLink {
                        StreamScreen(row: row, instances: instances, live: false, play: play, opensPerson: false)
                    } label: {
                        PlayRow(row: row, play: play)
                    }
                    .onAppear { if play.id == model.history.items.last?.id { Task { await model.history.loadMore() } } }
                }
                PageFooter(loading: model.history.loadingMore, error: model.history.pageError, retry: model.history.loadMore)
            }
        }
        .listStyle(.insetGrouped)
        .refreshable { await model.load() }
        .task { await model.load() }
    }

    private func window(_ title: String, _ window: TracearrUserStats.Window) -> some View {
        LabeledContent(title, value: "\(window.plays == 1 ? "1 play" : "\(window.plays.formatted()) plays") · \(TracearrFormat.duration(milliseconds: window.watchTimeMS))")
    }
}

/// Names a library: Tracearr's API sends library ids only.
private struct RenameLibrarySheet: View {
    let title: String
    let save: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String

    init(title: String, current: String, save: @escaping (String) -> Void) {
        self.title = title
        self.save = save
        _name = State(initialValue: current)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name, prompt: Text(title))
                } footer: {
                    Text("Tracearr doesn't send library names. Leave this empty to show what the library holds.")
                }
            }
            .navigationTitle("Rename Library")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        save(name)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}
